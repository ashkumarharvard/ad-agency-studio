//! Agency subscriptions on Stripe: Checkout, Customer Portal, cancel/resume and the webhook.
use serde_json::{Value as Json, json};
use trailbase_wasm::db::{Transaction, TxError, Value};
use trailbase_wasm::http::{HttpError, Json as JsonResp, Request, StatusCode};

use crate::net::{self, hmac_verify};
use crate::util::{R, Settings, auth_json, exec, http_err, i, int, internal, now, require_manager, rows, settings, txt};
use trailbase_wasm::http::Method;

const TOLERANCE_SECS: i64 = 300;
const MAX_EVENT_BYTES: u64 = 1024 * 1024;

pub async fn webhook(mut req: Request) -> Result<JsonResp<Json>, HttpError> {
  let header = req
    .header("stripe-signature")
    .and_then(|h| h.to_str().ok())
    .unwrap_or_default()
    .to_string();
  // Stripe events are small; refuse large unauthenticated bodies before reading them.
  let length = req
    .header("content-length")
    .and_then(|h| h.to_str().ok())
    .and_then(|h| h.parse::<u64>().ok());
  if !matches!(length, Some(n) if n <= MAX_EVENT_BYTES) {
    return Err(HttpError::status(StatusCode::PAYLOAD_TOO_LARGE));
  }
  let body = req
    .body()
    .contents()
    .await
    .map_err(|_| HttpError::status(StatusCode::BAD_REQUEST))?
    .to_vec();
  let st = settings().await.map_err(internal)?;
  if st.stripe_webhook_secret.is_empty() {
    return Err(http_err(
      StatusCode::SERVICE_UNAVAILABLE,
      "Stripe webhook secret is not configured",
    ));
  }
  if !verify_signature(&header, &body, &st.stripe_webhook_secret, now()) {
    return Err(http_err(StatusCode::BAD_REQUEST, "invalid Stripe signature"));
  }
  let event: Json = serde_json::from_slice(&body).map_err(|_| HttpError::status(StatusCode::BAD_REQUEST))?;
  handle(&event).await.map_err(internal)?;
  Ok(JsonResp(json!({ "received": true })))
}

/// Verifies `Stripe-Signature: t=<ts>,v1=<hex>[,v1=...]` over "<ts>.<body>".
fn verify_signature(header: &str, body: &[u8], secret: &str, now: i64) -> bool {
  let mut ts = None;
  let mut sigs = vec![];
  for part in header.split(',') {
    match part.trim().split_once('=') {
      Some(("t", v)) => ts = v.parse::<i64>().ok(),
      Some(("v1", v)) => sigs.push(v.to_string()),
      _ => {}
    }
  }
  let Some(ts) = ts else { return false };
  if (now - ts).abs() > TOLERANCE_SECS {
    return false;
  }
  let mut payload = format!("{ts}.").into_bytes();
  payload.extend_from_slice(body);
  sigs.iter().any(|s| hmac_verify(secret.as_bytes(), &payload, s))
}

async fn handle(ev: &Json) -> R<()> {
  let obj = &ev["data"]["object"];
  let str_of = |k: &str| obj[k].as_str().unwrap_or_default().to_string();
  match ev["type"].as_str().unwrap_or_default() {
    "checkout.session.completed" | "checkout.session.async_payment_succeeded" => {
      let status = str_of("payment_status");
      if status != "paid" && status != "no_payment_required" {
        return Ok(());
      }
      // Only Checkout Sessions created by `checkout` carry the agency id in their metadata.
      let Some(agency_id) = obj["metadata"]["agency_id"].as_str().and_then(|v| v.parse::<i64>().ok()) else {
        log::warn!("checkout {} without agency metadata ignored", str_of("id"));
        return Ok(());
      };
      exec(
        "UPDATE agencies SET stripe_customer_id = COALESCE(NULLIF(?, ''), stripe_customer_id), \
         stripe_subscription_id = COALESCE(NULLIF(?, ''), stripe_subscription_id), \
         cancel_at_period_end = 0 WHERE id = ?",
        vec![txt(str_of("customer")), txt(str_of("subscription")), int(agency_id)],
      )
      .await?;
      let amount = obj["amount_total"].as_f64().unwrap_or(0.0) / 100.0;
      mark_paid(agency_id, &this_month().await?, amount, &str_of("id"), None).await?;
    }
    "invoice.paid" => {
      let sub = subscription_of(obj).to_string();
      if sub.is_empty() {
        return Ok(());
      }
      // The first invoice of a subscription is covered by checkout.session.completed.
      if str_of("billing_reason") == "subscription_create" {
        return Ok(());
      }
      let Some(agency_id) = agency_for(&sub, &str_of("customer")).await? else {
        return Ok(());
      };
      let amount = obj["amount_paid"].as_f64().unwrap_or(0.0) / 100.0;
      let period_end = obj["lines"]["data"][0]["period"]["end"].as_i64();
      mark_paid(agency_id, &this_month().await?, amount, &str_of("id"), period_end).await?;
    }
    "invoice.payment_failed" => {
      let sub = subscription_of(obj).to_string();
      if sub.is_empty() {
        return Ok(());
      }
      if let Some(agency_id) = agency_for(&sub, &str_of("customer")).await? {
        exec(
          "UPDATE agencies SET subscription_status = 'past_due' WHERE id = ?",
          vec![int(agency_id)],
        )
        .await?;
      }
    }
    "customer.subscription.created" | "customer.subscription.updated" => {
      let Some(agency_id) = agency_for(&str_of("id"), &str_of("customer")).await? else {
        return Ok(());
      };
      sync_subscription(agency_id, obj).await?;
    }
    "customer.subscription.deleted" => {
      if let Some(agency_id) = agency_for(&str_of("id"), &str_of("customer")).await? {
        exec(
          "UPDATE agencies SET subscription_status = 'cancelled', cancel_at_period_end = 0 WHERE id = ?",
          vec![int(agency_id)],
        )
        .await?;
      }
    }
    _ => {}
  }
  Ok(())
}

async fn this_month() -> R<String> {
  let r = rows("SELECT strftime('%Y-%m', 'now')", vec![]).await?;
  Ok(crate::util::s(r.first().and_then(|r| r.first())))
}

/// End of the current billing period (top-level before Stripe API 2025-03, per item after).
fn period_end(sub: &Json) -> Option<i64> {
  sub["current_period_end"]
    .as_i64()
    .or(sub["items"]["data"][0]["current_period_end"].as_i64())
}

/// Copies a Stripe subscription's state onto its agency.
async fn sync_subscription(agency_id: i64, sub: &Json) -> R<()> {
  let status = match sub["status"].as_str().unwrap_or_default() {
    "active" | "trialing" => "active",
    "past_due" | "unpaid" | "incomplete" => "past_due",
    "canceled" | "incomplete_expired" => "cancelled",
    _ => return Ok(()),
  };
  // Stripe may express a scheduled cancellation either way.
  let cancelling = sub["cancel_at_period_end"].as_bool().unwrap_or(false) || sub["cancel_at"].as_i64().is_some();
  exec(
    "UPDATE agencies SET subscription_status = ?, cancel_at_period_end = ?, \
     stripe_subscription_id = COALESCE(NULLIF(?, ''), stripe_subscription_id), \
     paid_until = CASE WHEN ?4 IS NOT NULL AND ?1 = 'active' THEN MAX(COALESCE(paid_until, 0), ?4) ELSE paid_until END \
     WHERE id = ?5",
    vec![
      txt(status),
      int(cancelling as i64),
      txt(sub["id"].as_str().unwrap_or_default()),
      period_end(sub).map_or(Value::Null, int),
      int(agency_id),
    ],
  )
  .await?;
  Ok(())
}

/// Subscription an invoice belongs to (top-level field before Stripe API 2025-03, `parent` after).
fn subscription_of(invoice: &Json) -> &str {
  invoice["subscription"]
    .as_str()
    .or(invoice["parent"]["subscription_details"]["subscription"].as_str())
    .unwrap_or_default()
}

async fn agency_for(subscription: &str, customer: &str) -> R<Option<i64>> {
  if subscription.is_empty() && customer.is_empty() {
    return Ok(None);
  }
  let r = rows(
    "SELECT id FROM agencies WHERE (?1 != '' AND stripe_subscription_id = ?1) \
     OR (?2 != '' AND stripe_customer_id = ?2) ORDER BY stripe_subscription_id = ?1 DESC LIMIT 1",
    vec![txt(subscription), txt(customer)],
  )
  .await?;
  Ok(r.first().map(|r| i(r.first())))
}

/// Marks the pending payment (or records a new one) paid and extends the subscription.
/// Idempotent per Stripe object id, since Stripe may deliver an event more than once.
async fn mark_paid(agency_id: i64, period: &str, amount: f64, stripe_id: &str, until: Option<i64>) -> R<()> {
  // One transaction, so concurrent or retried deliveries credit exactly once.
  let err = |e: TxError| format!("{e:?}");
  let mut tx = Transaction::begin().map_err(err)?;
  let seen = tx
    .query(
      "SELECT 1 FROM payments WHERE agency_id = ? AND reference = ? AND status = 'paid'",
      &[int(agency_id), txt(stripe_id)],
    )
    .map_err(err)?;
  if !seen.is_empty() {
    return Ok(());
  }
  let params = [int(agency_id), txt(period), Value::Real(amount), txt(stripe_id)];
  let updated = tx
    .execute(
      "UPDATE payments SET status = 'paid', reference = ?4, \
       amount = CASE WHEN ?3 > 0 THEN ?3 ELSE amount END \
       WHERE id = (SELECT id FROM payments WHERE agency_id = ?1 AND period = ?2 AND status = 'pending' \
       ORDER BY created DESC LIMIT 1)",
      &params,
    )
    .map_err(err)?;
  if updated == 0 {
    tx.execute(
      "INSERT INTO payments (agency_id, amount, period, status, reference, created_by) \
       SELECT a.id, CASE WHEN ?3 > 0 THEN ?3 ELSE a.monthly_fee END, ?2, 'paid', ?4, \
       COALESCE((SELECT user FROM members WHERE agency_id = a.id AND role = 'manager' ORDER BY id LIMIT 1), \
                (SELECT id FROM _user WHERE admin = 1 LIMIT 1)) \
       FROM agencies a WHERE a.id = ?1",
      &params,
    )
    .map_err(err)?;
  }
  tx.execute(
    "UPDATE agencies SET subscription_status = 'active', paid_until = CASE WHEN ?2 IS NOT NULL \
     THEN MAX(COALESCE(paid_until, 0), ?2) ELSE MAX(COALESCE(paid_until, 0), unixepoch()) + 30 * 86400 END \
     WHERE id = ?1",
    &[int(agency_id), until.map_or(Value::Null, int)],
  )
  .map_err(err)?;
  tx.commit().map_err(err)
}

struct Agency {
  name: String,
  customer: String,
  subscription: String,
  status: String,
  price: String,
}

async fn agency(agency_id: i64, st: &Settings) -> Result<Agency, HttpError> {
  let r = rows(
    "SELECT name, COALESCE(stripe_customer_id, ''), COALESCE(stripe_subscription_id, ''), \
     subscription_status, COALESCE(NULLIF(stripe_price_id, ''), ?) FROM agencies WHERE id = ?",
    vec![txt(st.stripe_price_id.clone()), int(agency_id)],
  )
  .await
  .map_err(internal)?;
  let r = r.into_iter().next().ok_or_else(|| HttpError::status(StatusCode::NOT_FOUND))?;
  let g = |n: usize| crate::util::s(r.get(n));
  Ok(Agency { name: g(0), customer: g(1), subscription: g(2), status: g(3), price: g(4) })
}

async fn stripe_call(st: &Settings, method: Method, path: &str, pairs: &[(&str, String)]) -> Result<Json, HttpError> {
  if st.stripe_secret_key.is_empty() {
    return Err(http_err(
      StatusCode::SERVICE_UNAVAILABLE,
      "Card payments are not set up yet. Ask the platform admin to add the Stripe secret key.",
    ));
  }
  let base = if st.stripe_api.is_empty() { "https://api.stripe.com" } else { &st.stripe_api };
  let body = url::form_urlencoded::Serializer::new(String::new())
    .extend_pairs(pairs.iter().map(|(k, v)| (*k, v.as_str())))
    .finish();
  let headers = [
    ("authorization", format!("Bearer {}", st.stripe_secret_key)),
    ("content-type", "application/x-www-form-urlencoded".to_string()),
  ];
  net::send(method, &format!("{base}{path}"), &headers, body.into_bytes())
    .await
    .and_then(|r| r.json())
    .map_err(|e| http_err(StatusCode::BAD_GATEWAY, format!("Stripe: {e}")))
}

/// Where Stripe sends the manager back to: the app's own URL if given, else the public URL.
fn return_url(body: &Json, st: &Settings) -> Result<String, HttpError> {
  let url = body["return_url"].as_str().unwrap_or(&st.public_url).to_string();
  match url::Url::parse(&url) {
    Ok(u) if u.scheme() == "https" || u.scheme() == "http" => Ok(url),
    _ => Err(http_err(StatusCode::BAD_REQUEST, "return_url must be an http(s) URL")),
  }
}

fn agency_id(body: &Json) -> Result<i64, HttpError> {
  body["agency_id"]
    .as_i64()
    .ok_or_else(|| http_err(StatusCode::BAD_REQUEST, "agency_id is required"))
}

/// POST /api/agency/stripe/checkout {"agency_id", "return_url"} -> {"url"}: starts a subscription.
pub async fn checkout(mut req: Request) -> Result<JsonResp<Json>, HttpError> {
  let (uid, body) = auth_json(&mut req).await?;
  let agency_id = agency_id(&body)?;
  require_manager(&uid, agency_id).await?;
  let st = settings().await.map_err(internal)?;
  let a = agency(agency_id, &st).await?;
  if !a.subscription.is_empty() && (a.status == "active" || a.status == "past_due") {
    return Err(http_err(
      StatusCode::CONFLICT,
      "This agency already has a subscription. Use Manage billing to change or cancel it.",
    ));
  }
  if a.price.is_empty() {
    return Err(http_err(
      StatusCode::SERVICE_UNAVAILABLE,
      "No subscription price is set. Ask the platform admin to add a Stripe price ID.",
    ));
  }
  let back = return_url(&body, &st)?;
  let id = agency_id.to_string();
  let mut pairs = vec![
    ("mode", "subscription".to_string()),
    ("line_items[0][price]", a.price),
    ("line_items[0][quantity]", "1".into()),
    ("client_reference_id", format!("agency-{id}")),
    ("metadata[agency_id]", id.clone()),
    ("subscription_data[metadata][agency_id]", id.clone()),
    ("subscription_data[description]", format!("Ad Agency Studio: {}", a.name)),
    ("success_url", back.clone()),
    ("cancel_url", back),
  ];
  if a.customer.is_empty() {
    let email = rows("SELECT email FROM _user WHERE id = ?", vec![Value::Blob(uid)])
      .await
      .map_err(internal)?;
    pairs.push(("customer_email", crate::util::s(email.first().and_then(|r| r.first()))));
  } else {
    pairs.push(("customer", a.customer));
  }
  let v = stripe_call(&st, Method::POST, "/v1/checkout/sessions", &pairs).await?;
  Ok(JsonResp(json!({ "url": v["url"] })))
}

/// POST /api/agency/stripe/portal {"agency_id", "return_url"} -> {"url"}: card, invoices, cancel.
pub async fn portal(mut req: Request) -> Result<JsonResp<Json>, HttpError> {
  let (uid, body) = auth_json(&mut req).await?;
  let agency_id = agency_id(&body)?;
  require_manager(&uid, agency_id).await?;
  let st = settings().await.map_err(internal)?;
  let a = agency(agency_id, &st).await?;
  if a.customer.is_empty() {
    return Err(http_err(StatusCode::CONFLICT, "Subscribe first; there is no Stripe billing account yet."));
  }
  let pairs = [("customer", a.customer), ("return_url", return_url(&body, &st)?)];
  let v = stripe_call(&st, Method::POST, "/v1/billing_portal/sessions", &pairs).await?;
  Ok(JsonResp(json!({ "url": v["url"] })))
}

/// POST /api/agency/stripe/cancel {"agency_id", "resume": false}: cancels at the end of the paid
/// period (or undoes that). The agency keeps access until then.
pub async fn cancel(mut req: Request) -> Result<JsonResp<Json>, HttpError> {
  let (uid, body) = auth_json(&mut req).await?;
  let agency_id = agency_id(&body)?;
  require_manager(&uid, agency_id).await?;
  let st = settings().await.map_err(internal)?;
  let a = agency(agency_id, &st).await?;
  if a.subscription.is_empty() || a.status == "cancelled" {
    return Err(http_err(StatusCode::CONFLICT, "This agency has no active subscription."));
  }
  let resume = body["resume"].as_bool().unwrap_or(false);
  let path = format!("/v1/subscriptions/{}", a.subscription);
  let pairs = [("cancel_at_period_end", (!resume).to_string())];
  let sub = stripe_call(&st, Method::POST, &path, &pairs).await?;
  sync_subscription(agency_id, &sub).await.map_err(internal)?;
  Ok(JsonResp(json!({
    "cancel_at_period_end": sub["cancel_at_period_end"],
    "period_end": period_end(&sub),
  })))
}

/// Flags subscriptions unpaid for more than three days past their paid period.
pub async fn expire_subscriptions() -> String {
  match exec(
    "UPDATE agencies SET subscription_status = 'past_due' WHERE subscription_status = 'active' \
     AND paid_until IS NOT NULL AND paid_until < unixepoch() - 3 * 86400",
    vec![],
  )
  .await
  {
    Ok(n) => format!("{n} subscription(s) marked past_due"),
    Err(e) => e,
  }
}

#[cfg(test)]
mod tests {
  use super::*;

  #[test]
  fn signature() {
    let body = br#"{"id":"evt_1"}"#;
    let mut payload = b"1700000000.".to_vec();
    payload.extend_from_slice(body);
    let sig = crate::net::hmac_hex(b"whsec_test", &payload);
    let header = format!("t=1700000000,v1=deadbeef,v1={sig}");
    assert!(verify_signature(&header, body, "whsec_test", 1700000100));
    assert!(!verify_signature(&header, body, "whsec_other", 1700000100));
    assert!(!verify_signature(&header, body, "whsec_test", 1700001000));
  }

  #[test]
  fn subscription_period_end() {
    assert_eq!(period_end(&json!({"current_period_end": 5})), Some(5));
    assert_eq!(period_end(&json!({"items": {"data": [{"current_period_end": 7}]}})), Some(7));
    assert_eq!(period_end(&json!({})), None);
  }
}
