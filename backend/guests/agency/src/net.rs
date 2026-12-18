use hmac::{Hmac, Mac};
use serde_json::Value;
use sha2::Sha256;
use trailbase_wasm::http::Method;
use trailbase_wasm::time::Duration;
use wstd::http::{Body, Client};

use crate::util::R;

pub struct Resp {
    pub status: u16,
    pub body: Vec<u8>,
}

impl Resp {
    /// Parses a JSON body, turning non-2xx answers into readable errors.
    pub fn json(&self) -> R<Value> {
        let parsed: Option<Value> = serde_json::from_slice(&self.body).ok();
        match parsed {
            Some(v) if self.status < 300 => Ok(v),
            Some(v) => Err(format!("HTTP {}: {}", self.status, api_error(&v))),
            None => Err(format!(
                "HTTP {}: {}",
                self.status,
                String::from_utf8_lossy(&self.body)
                    .chars()
                    .take(300)
                    .collect::<String>()
            )),
        }
    }
}

fn api_error(v: &Value) -> String {
    let e = &v["error"];
    e["message"]
        .as_str()
        .or(v["error_description"].as_str())
        .or(e.as_str())
        .map(str::to_string)
        .unwrap_or_else(|| v.to_string().chars().take(300).collect())
}

pub async fn send(method: Method, url: &str, headers: &[(&str, String)], body: Vec<u8>) -> R<Resp> {
    // Query strings may carry tokens or app secrets; keep them out of user-visible errors.
    let shown = url.split('?').next().unwrap_or_default();
    let mut b = http::Request::builder().method(method).uri(url);
    for (k, v) in headers {
        b = b.header(*k, v.as_str());
    }
    if !body.is_empty() {
        // Send a fixed length instead of chunked encoding; TikTok uploads require it.
        b = b.header("content-length", body.len());
    }
    let req = b
        .body(Body::from(body))
        .map_err(|e| format!("bad request to {shown}: {e}"))?;
    let mut client = Client::new();
    client.set_connect_timeout(Duration::from_secs(20));
    client.set_first_byte_timeout(Duration::from_secs(300));
    let mut resp = client
        .send(req)
        .await
        .map_err(|e| format!("request to {shown} failed: {e}"))?;
    let status = resp.status().as_u16();
    let body = resp
        .body_mut()
        .contents()
        .await
        .map_err(|e| format!("reading response from {shown} failed: {e}"))?
        .to_vec();
    Ok(Resp { status, body })
}

pub async fn get(url: &str, headers: &[(&str, String)]) -> R<Resp> {
    send(Method::GET, url, headers, vec![]).await
}

pub async fn post_form(url: &str, pairs: &[(&str, &str)]) -> R<Resp> {
    let body = url::form_urlencoded::Serializer::new(String::new())
        .extend_pairs(pairs)
        .finish();
    let ct = (
        "content-type",
        "application/x-www-form-urlencoded".to_string(),
    );
    send(Method::POST, url, &[ct], body.into_bytes()).await
}

/// Builds a multipart/form-data body with text fields and one file.
pub fn multipart(
    fields: &[(&str, &str)],
    file_field: &str,
    filename: &str,
    ctype: &str,
    data: &[u8],
) -> (String, Vec<u8>) {
    let boundary = format!("----agencystudio{}", hex::encode(random_bytes(12)));
    let mut out = Vec::with_capacity(data.len() + 1024);
    for (k, v) in fields {
        out.extend_from_slice(
            format!("--{boundary}\r\nContent-Disposition: form-data; name=\"{k}\"\r\n\r\n{v}\r\n")
                .as_bytes(),
        );
    }
    out.extend_from_slice(
    format!(
      "--{boundary}\r\nContent-Disposition: form-data; name=\"{file_field}\"; filename=\"{filename}\"\r\nContent-Type: {ctype}\r\n\r\n"
    )
    .as_bytes(),
  );
    out.extend_from_slice(data);
    out.extend_from_slice(format!("\r\n--{boundary}--\r\n").as_bytes());
    (format!("multipart/form-data; boundary={boundary}"), out)
}

pub fn random_bytes(n: usize) -> Vec<u8> {
    let mut buf = vec![0u8; n];
    wstd::rand::get_random_bytes(&mut buf);
    buf
}

pub fn hmac_hex(key: &[u8], msg: &[u8]) -> String {
    let mut mac = Hmac::<Sha256>::new_from_slice(key).expect("HMAC accepts any key length");
    mac.update(msg);
    hex::encode(mac.finalize().into_bytes())
}

pub fn hmac_verify(key: &[u8], msg: &[u8], sig_hex: &str) -> bool {
    let Ok(sig) = hex::decode(sig_hex) else {
        return false;
    };
    let mut mac = Hmac::<Sha256>::new_from_slice(key).expect("HMAC accepts any key length");
    mac.update(msg);
    mac.verify_slice(&sig).is_ok()
}
