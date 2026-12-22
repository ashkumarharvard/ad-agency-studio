//! TrailBase WASM handlers and jobs for Ad Agency Studio.
//!
//! Build with `make` and copy `agency.wasm` into `<traildepot>/wasm/`. See README.md.
#![forbid(unsafe_code)]

mod generation;
mod net;
mod oauth;
mod publish;
mod stripe;
mod team;
mod util;

use serde_json::json;
use trailbase_wasm::http::{HttpRoute, Json, routing};
use trailbase_wasm::job::Job;
use trailbase_wasm::{Guest, export};

struct Agency;

impl Guest for Agency {
  fn http_handlers() -> Vec<HttpRoute> {
    vec![
      routing::get("/api/agency/health", async |_| {
        Json(json!({ "ok": true, "version": env!("CARGO_PKG_VERSION") }))
      }),
      routing::post("/api/agency/stripe/webhook", stripe::webhook),
      routing::post("/api/agency/stripe/checkout", stripe::checkout),
      routing::post("/api/agency/stripe/portal", stripe::portal),
      routing::post("/api/agency/stripe/cancel", stripe::cancel),
      routing::post("/api/agency/team/artist-login", team::create_artist_login),
      routing::get("/api/agency/me/password-status", team::password_status),
      routing::post("/api/agency/oauth/{platform}/start", oauth::start),
      routing::get("/api/agency/oauth/{platform}/callback", oauth::callback),
      routing::get("/api/agency/media/{id}/{sig}", publish::media),
      routing::get("/api/agency/media/{id}/{sig}/jpeg", publish::media_jpeg),
    ]
  }

  fn job_handlers() -> Vec<Job> {
    vec![
      // Every minute, with a 15 minute budget for slow video uploads.
      Job::new("publish-due-posts", "0 * * * * *", Some(15 * 60 * 1000), async || {
        publish::run_due().await
      })
      .expect("valid cron spec"),
      // Every minute: resume abandoned video jobs and check costs against OpenRouter's billing.
      Job::new("reconcile-generations", "30 * * * * *", Some(5 * 60 * 1000), async || {
        generation::reconcile().await
      })
      .expect("valid cron spec"),
      Job::hourly("expire-subscriptions", async || stripe::expire_subscriptions().await),
    ]
  }
}

export!(Agency);
