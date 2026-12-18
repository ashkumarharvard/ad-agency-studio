use trailbase_wasm::db::{Value, execute, query};
use trailbase_wasm::http::{HttpError, StatusCode};

pub type R<T> = Result<T, String>;

pub async fn rows(sql: &str, params: Vec<Value>) -> R<Vec<Vec<Value>>> {
    query(sql, params)
        .await
        .map_err(|e| format!("database error: {e}"))
}

pub async fn exec(sql: &str, params: Vec<Value>) -> R<usize> {
    execute(sql, params)
        .await
        .map_err(|e| format!("database error: {e}"))
}

pub fn s(v: Option<&Value>) -> String {
    match v {
        Some(Value::Text(t)) => t.clone(),
        Some(Value::Integer(i)) => i.to_string(),
        Some(Value::Real(f)) => f.to_string(),
        _ => String::new(),
    }
}

pub fn i(v: Option<&Value>) -> i64 {
    match v {
        Some(Value::Integer(i)) => *i,
        Some(Value::Real(f)) => *f as i64,
        Some(Value::Text(t)) => t.parse().unwrap_or(0),
        _ => 0,
    }
}

pub fn txt(v: impl Into<String>) -> Value {
    Value::Text(v.into())
}

pub fn int(v: i64) -> Value {
    Value::Integer(v)
}

pub fn now() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
}

pub fn http_err(status: StatusCode, msg: impl ToString) -> HttpError {
    HttpError::message(status, msg)
}

pub fn internal(msg: impl ToString) -> HttpError {
    let msg = msg.to_string();
    log::warn!("{msg}");
    HttpError::message(StatusCode::INTERNAL_SERVER_ERROR, msg)
}

/// Admin-managed platform configuration (table `platform_settings`).
pub struct Settings {
    pub public_url: String,
    pub stripe_webhook_secret: String,
    pub graph: String,
    pub tiktok: String,
    pub media_secret: String,
}

pub async fn settings() -> R<Settings> {
    let r = rows(
    "SELECT public_url, stripe_webhook_secret, facebook_graph_base, tiktok_api_base, media_secret \
     FROM platform_settings WHERE id = 1",
    vec![],
  )
  .await?;
    let r = r
        .into_iter()
        .next()
        .ok_or("platform_settings row is missing")?;
    let g = |n: usize| s(r.get(n)).trim().trim_end_matches('/').to_string();
    Ok(Settings {
        public_url: g(0),
        stripe_webhook_secret: g(1),
        graph: g(2),
        tiktok: g(3),
        media_secret: g(4),
    })
}

/// Meta and TikTok developer apps of an agency customer (table `customers`).
pub struct CustomerApps {
    pub facebook_app_id: String,
    pub facebook_app_secret: String,
    pub tiktok_client_key: String,
    pub tiktok_client_secret: String,
}

pub async fn customer_apps(customer_id: i64) -> R<CustomerApps> {
    let r = rows(
        "SELECT facebook_app_id, facebook_app_secret, tiktok_client_key, tiktok_client_secret \
     FROM customers WHERE id = ?",
        vec![int(customer_id)],
    )
    .await?;
    let r = r
        .into_iter()
        .next()
        .ok_or("This customer no longer exists.")?;
    let g = |n: usize| s(r.get(n)).trim().to_string();
    Ok(CustomerApps {
        facebook_app_id: g(0),
        facebook_app_secret: g(1),
        tiktok_client_key: g(2),
        tiktok_client_secret: g(3),
    })
}
