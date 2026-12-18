//! Stripe webhook: confirms monthly agency fees automatically.
use serde_json::{Value as Json, json};
use trailbase_wasm::db::{Transaction, TxError, Value};
use trailbase_wasm::http::{HttpError, Json as JsonResp, Request, StatusCode};

use crate::net::hmac_verify;
use crate::util::{R, exec, http_err, i, int, internal, now, rows, settings, txt};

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
        return Err(http_err(
            StatusCode::BAD_REQUEST,
            "invalid Stripe signature",
        ));
    }
    let event: Json =
        serde_json::from_slice(&body).map_err(|_| HttpError::status(StatusCode::BAD_REQUEST))?;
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
    sigs.iter()
        .any(|s| hmac_verify(secret.as_bytes(), &payload, s))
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
            // Set by the app's "Pay by card" button: agency-<id>-<yyyy-mm>.
            let reference = str_of("client_reference_id");
            let Some((agency_id, period)) = parse_reference(&reference) else {
                log::warn!("checkout without agency reference: {reference}");
                return Ok(());
            };
            let amount = obj["amount_total"].as_f64().unwrap_or(0.0) / 100.0;
            mark_paid(agency_id, &period, amount, &str_of("id")).await?;
            let customer = str_of("customer");
            if !customer.is_empty() {
                exec(
                    "UPDATE agencies SET stripe_customer_id = ? WHERE id = ?",
                    vec![txt(customer), int(agency_id)],
                )
                .await?;
            }
        }
        "invoice.paid" => {
            if subscription_of(obj).is_empty() {
                return Ok(());
            }
            // The first invoice of a subscription is covered by checkout.session.completed.
            if str_of("billing_reason") == "subscription_create" {
                return Ok(());
            }
            let Some(agency_id) = agency_for_customer(&str_of("customer")).await? else {
                return Ok(());
            };
            let period = rows("SELECT strftime('%Y-%m', 'now')", vec![]).await?;
            let period = crate::util::s(period.first().and_then(|r| r.first()));
            let amount = obj["amount_paid"].as_f64().unwrap_or(0.0) / 100.0;
            mark_paid(agency_id, &period, amount, &str_of("id")).await?;
        }
        "invoice.payment_failed" => {
            if subscription_of(obj).is_empty() {
                return Ok(());
            }
            exec(
                "UPDATE agencies SET subscription_status = 'past_due' WHERE stripe_customer_id = ?",
                vec![txt(str_of("customer"))],
            )
            .await?;
        }
        "customer.subscription.deleted" => {
            exec(
        "UPDATE agencies SET subscription_status = 'cancelled' WHERE stripe_customer_id = ?",
        vec![txt(str_of("customer"))],
      )
      .await?;
        }
        _ => {}
    }
    Ok(())
}

/// Subscription an invoice belongs to (top-level field before Stripe API 2025-03, `parent` after).
fn subscription_of(invoice: &Json) -> &str {
    invoice["subscription"]
        .as_str()
        .or(invoice["parent"]["subscription_details"]["subscription"].as_str())
        .unwrap_or_default()
}

fn parse_reference(r: &str) -> Option<(i64, String)> {
    let rest = r.strip_prefix("agency-")?;
    let (id, period) = rest.split_once('-')?;
    Some((id.parse().ok()?, period.to_string()))
}

async fn agency_for_customer(customer: &str) -> R<Option<i64>> {
    if customer.is_empty() {
        return Ok(None);
    }
    let r = rows(
        "SELECT id FROM agencies WHERE stripe_customer_id = ?",
        vec![txt(customer)],
    )
    .await?;
    Ok(r.first().map(|r| i(r.first())))
}

/// Marks the pending payment (or records a new one) paid and extends the subscription.
/// Idempotent per Stripe object id, since Stripe may deliver an event more than once.
async fn mark_paid(agency_id: i64, period: &str, amount: f64, stripe_id: &str) -> R<()> {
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
    let params = [
        int(agency_id),
        txt(period),
        Value::Real(amount),
        txt(stripe_id),
    ];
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
        "UPDATE agencies SET subscription_status = 'active', \
     paid_until = MAX(COALESCE(paid_until, 0), unixepoch()) + 30 * 86400 WHERE id = ?",
        &[int(agency_id)],
    )
    .map_err(err)?;
    tx.commit().map_err(err)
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
    fn reference() {
        assert_eq!(
            parse_reference("agency-12-2026-12"),
            Some((12, "2026-12".into()))
        );
        assert_eq!(parse_reference("other"), None);
    }
}
