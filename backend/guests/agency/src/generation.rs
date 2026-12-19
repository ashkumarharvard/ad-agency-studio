//! Reconciles the generation outbox (`usage_records`) with OpenRouter's own billing records.
//!
//! The app writes a 'started' row before each OpenRouter call and completes it afterwards. This job
//! finishes video jobs whose tab was closed, marks abandoned text/image calls as interrupted,
//! replaces reported costs with OpenRouter's billed `total_cost`, and snapshots each agency key's
//! spend so managers can compare the app's total with each customer's OpenRouter bill.
use serde_json::Value as Json;

use crate::net;
use crate::util::{R, exec, i, int, now, rows, s, settings, txt};
use trailbase_wasm::db::Value;

/// Text and image calls finish within minutes; rows still 'started' after this were abandoned.
const ABANDONED_SECS: i64 = 30 * 60;
/// The app polls a video job for up to 20 minutes; after that the server takes it over.
const VIDEO_TAKEOVER_SECS: i64 = 25 * 60;
/// OpenRouter needs a moment after a response before its generation record is queryable.
const VERIFY_DELAY_SECS: i64 = 15;
const MAX_VERIFY_ATTEMPTS: i64 = 20;
const KEY_CHECK_SECS: i64 = 5 * 60;

pub async fn reconcile() -> String {
  let st = match settings().await {
    Ok(st) => st,
    Err(e) => return e,
  };
  let base = if st.openrouter_api.is_empty() {
    "https://openrouter.ai/api/v1".to_string()
  } else {
    st.openrouter_api
  };
  let mut out = vec![];
  for (name, r) in [
    ("videos", resume_videos(&base).await),
    ("interrupted", mark_interrupted().await),
    ("verified", verify_costs(&base).await),
    ("keys", snapshot_keys(&base).await),
  ] {
    out.push(match r {
      Ok(n) => format!("{name}: {n}"),
      Err(e) => format!("{name}: error {e}"),
    });
  }
  out.join(", ")
}

fn auth(key: &str) -> [(&'static str, String); 1] {
  [("authorization", format!("Bearer {key}"))]
}

fn usable_key(key: &str) -> bool {
  !key.is_empty() && !key.contains("FAKE")
}

fn num(v: &Json) -> Option<f64> {
  v.as_f64().or_else(|| v.as_str().and_then(|s| s.parse().ok()))
}

/// Polls video jobs still 'started' (the app closed while waiting) and records their outcome.
async fn resume_videos(base: &str) -> R<usize> {
  let pending = rows(
    "SELECT u.id, u.job_id, COALESCE(c.openrouter_key, '') FROM usage_records u \
     JOIN customers c ON c.id = u.customer_id \
     WHERE u.status = 'started' AND u.job_id IS NOT NULL AND u.job_id != '' \
     AND COALESCE(u.updated, u.created) < unixepoch() - ? LIMIT 20",
    vec![int(VIDEO_TAKEOVER_SECS)],
  )
  .await?;
  let mut done = 0;
  for r in pending {
    let (id, job, key) = (i(r.first()), s(r.get(1)), s(r.get(2)));
    if !usable_key(&key) || !job.chars().all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_') {
      continue;
    }
    let resp = net::get(&format!("{base}/videos/{job}"), &auth(&key)).await;
    let v = match resp.and_then(|r| r.json()) {
      Ok(v) => v,
      Err(e) => {
        log::warn!("video job {job}: {e}");
        continue;
      }
    };
    match v["status"].as_str().unwrap_or_default() {
      "completed" => {
        let u = &v["usage"];
        exec(
          "UPDATE usage_records SET status = 'succeeded', cost = ?, generation_id = ?, \
           prompt_tokens = ?, completion_tokens = ?, total_tokens = ? WHERE id = ? AND status = 'started'",
          vec![
            Value::Real(num(&u["cost"]).unwrap_or(0.0)),
            txt(v["generation_id"].as_str().unwrap_or_default()),
            int(u["prompt_tokens"].as_i64().unwrap_or(0)),
            int(u["completion_tokens"].as_i64().unwrap_or(0)),
            int(u["total_tokens"].as_i64().unwrap_or(0)),
            int(id),
          ],
        )
        .await?;
        done += 1;
      }
      st @ ("failed" | "cancelled" | "expired") => {
        let err = format!("Video job {st}: {}", v["error"].as_str().unwrap_or_default());
        exec(
          "UPDATE usage_records SET status = 'failed', error = ? WHERE id = ? AND status = 'started'",
          vec![txt(err), int(id)],
        )
        .await?;
        done += 1;
      }
      _ => {}
    }
  }
  Ok(done)
}

/// Text/image calls have no job to poll; if the app never completed them, flag them for review.
async fn mark_interrupted() -> R<usize> {
  exec(
    "UPDATE usage_records SET status = 'interrupted', error = 'The app closed before OpenRouter \
     answered, so no cost was reported. Any charge shows in the OpenRouter key total.' \
     WHERE status = 'started' AND (job_id IS NULL OR job_id = '') AND created < unixepoch() - ?",
    vec![int(ABANDONED_SECS)],
  )
  .await
}

/// Replaces reported costs with OpenRouter's billed total for each generation id.
async fn verify_costs(base: &str) -> R<usize> {
  let todo = rows(
    "SELECT u.id, u.generation_id, COALESCE(c.openrouter_key, '') FROM usage_records u \
     JOIN customers c ON c.id = u.customer_id \
     WHERE u.status = 'succeeded' AND u.verified_at IS NULL AND u.generation_id IS NOT NULL \
     AND u.generation_id != '' AND u.check_attempts < ? AND COALESCE(u.updated, u.created) < unixepoch() - ? \
     ORDER BY u.check_attempts, u.id LIMIT 25",
    vec![int(MAX_VERIFY_ATTEMPTS), int(VERIFY_DELAY_SECS)],
  )
  .await?;
  let mut verified = 0;
  for r in todo {
    let (id, gen_id, key) = (i(r.first()), s(r.get(1)), s(r.get(2)));
    let looked_up = if usable_key(&key) {
      let url = url::Url::parse_with_params(&format!("{base}/generation"), &[("id", gen_id.as_str())])
        .map_err(|e| e.to_string())?;
      net::get(url.as_str(), &auth(&key)).await.and_then(|r| r.json())
    } else {
      Err("no usable OpenRouter key".into())
    };
    let data = looked_up.as_ref().ok().map(|v| &v["data"]);
    match data.and_then(|d| num(&d["total_cost"]).map(|c| (d, c))) {
      Some((d, cost)) => {
        let p = d["native_tokens_prompt"].as_i64().unwrap_or(0);
        let c = d["native_tokens_completion"].as_i64().unwrap_or(0);
        exec(
          "UPDATE usage_records SET billed_cost = ?, verified_at = ?, \
           prompt_tokens = CASE WHEN ?3 + ?4 > 0 THEN ?3 ELSE prompt_tokens END, \
           completion_tokens = CASE WHEN ?3 + ?4 > 0 THEN ?4 ELSE completion_tokens END, \
           total_tokens = CASE WHEN ?3 + ?4 > 0 THEN ?3 + ?4 ELSE total_tokens END WHERE id = ?5",
          vec![Value::Real(cost), int(now()), int(p), int(c), int(id)],
        )
        .await?;
        verified += 1;
      }
      None => {
        if let Err(e) = &looked_up {
          log::info!("generation {gen_id} not verified yet: {e}");
        }
        exec(
          "UPDATE usage_records SET check_attempts = check_attempts + 1 WHERE id = ?",
          vec![int(id)],
        )
        .await?;
      }
    }
  }
  Ok(verified)
}

/// Stores OpenRouter's own spend for each customer key (this UTC month and lifetime).
async fn snapshot_keys(base: &str) -> R<usize> {
  let customers = rows(
    "SELECT id, openrouter_key FROM customers WHERE openrouter_key != '' \
     AND COALESCE(openrouter_checked_at, 0) < unixepoch() - ?",
    vec![int(KEY_CHECK_SECS)],
  )
  .await?;
  let mut n = 0;
  for r in customers {
    let (id, key) = (i(r.first()), s(r.get(1)));
    if !usable_key(&key) {
      continue;
    }
    match net::get(&format!("{base}/key"), &auth(&key)).await.and_then(|r| r.json()) {
      Ok(v) => {
        let d = &v["data"];
        exec(
          "UPDATE customers SET openrouter_usage_month = ?, openrouter_usage_total = ?, \
           openrouter_limit = ?, openrouter_limit_remaining = ?, \
           openrouter_checked_at = ?, openrouter_check_error = NULL WHERE id = ?",
          vec![
            num(&d["usage_monthly"]).map_or(Value::Null, Value::Real),
            num(&d["usage"]).map_or(Value::Null, Value::Real),
            num(&d["limit"]).map_or(Value::Null, Value::Real),
            num(&d["limit_remaining"]).map_or(Value::Null, Value::Real),
            int(now()),
            int(id),
          ],
        )
        .await?;
        n += 1;
      }
      Err(e) => {
        exec(
          "UPDATE customers SET openrouter_checked_at = ?, openrouter_check_error = ? WHERE id = ?",
          vec![int(now()), txt(e), int(id)],
        )
        .await?;
      }
    }
  }
  Ok(n)
}
