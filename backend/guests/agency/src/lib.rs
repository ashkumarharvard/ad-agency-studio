//! TrailBase WASM handlers and jobs for Ad Agency Studio.
//!
//! Build with `make` and copy `agency.wasm` into `<traildepot>/wasm/`. See README.md.
#![forbid(unsafe_code)]

mod net;
mod oauth;
mod publish;
mod stripe;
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
            routing::post("/api/agency/oauth/{platform}/start", oauth::start),
            routing::get("/api/agency/oauth/{platform}/callback", oauth::callback),
            routing::get("/api/agency/media/{id}/{sig}", publish::media),
        ]
    }

    fn job_handlers() -> Vec<Job> {
        vec![
            // Every minute, with a 15 minute budget for slow video uploads.
            Job::new(
                "publish-due-posts",
                "0 * * * * *",
                Some(15 * 60 * 1000),
                async || publish::run_due().await,
            )
            .expect("valid cron spec"),
            Job::hourly("expire-subscriptions", async || {
                stripe::expire_subscriptions().await
            }),
        ]
    }
}

export!(Agency);
