//! Publishes due calendar posts to Facebook, Instagram and TikTok.
use serde_json::{Value as Json, json};
use trailbase_wasm::db::Value;
use trailbase_wasm::http::{HttpError, Method, Request, StatusCode};
use trailbase_wasm::time::{Duration, Timer};
use wstd::http::Body;

use crate::net::{self, hmac_hex, hmac_verify};
use crate::util::{R, Settings, customer_apps, exec, http_err, i, int, internal, now, rows, s, settings, txt};

const MB: usize = 1024 * 1024;

/// Job runs stop claiming new posts after this, so nothing claimed is left unpublished.
const BUDGET_SECS: i64 = 10 * 60;

enum Outcome {
  Posted(String),
  /// TikTok accepted the upload but is still processing it (publish id).
  Pending(String),
}

pub async fn run_due() -> String {
  let _ = exec(
    "UPDATE schedules SET status = 'failed', error = 'Publishing did not finish; schedule it again' \
     WHERE status = 'publishing' AND external_post_id IS NULL AND attempted_at < unixepoch() - 1800",
    vec![],
  )
  .await;
  let st = match settings().await {
    Ok(st) => st,
    Err(e) => return format!("settings: {e}"),
  };
  let start = now();
  let checked = check_pending_tiktok(&st, start).await;
  let (mut ok, mut failed, mut pending) = (0, 0, 0);
  while now() - start < BUDGET_SECS {
    // Claiming atomically keeps overlapping job runs from posting twice.
    let claimed = match rows(
      "UPDATE schedules SET status = 'publishing', attempted_at = unixepoch(), error = NULL, \
       external_post_id = NULL \
       WHERE id = (SELECT id FROM schedules WHERE status = 'scheduled' AND approval = 'approved' \
       AND scheduled_at <= unixepoch() \
       ORDER BY scheduled_at LIMIT 1) RETURNING id",
      vec![],
    )
    .await
    {
      Ok(r) => r,
      Err(e) => return format!("claim failed: {e}"),
    };
    let Some(row) = claimed.first() else { break };
    let id = i(row.first());
    let update = match publish_one(&st, id).await {
      Ok(Outcome::Posted(post_id)) => {
        ok += 1;
        mark_posted(id, post_id).await
      }
      Ok(Outcome::Pending(publish_id)) => {
        pending += 1;
        exec(
          "UPDATE schedules SET external_post_id = ? WHERE id = ?",
          vec![txt(publish_id), int(id)],
        )
        .await
      }
      Err(e) => {
        failed += 1;
        log::warn!("schedule {id} failed: {e}");
        mark_failed(id, e).await
      }
    };
    if let Err(e) = update {
      log::warn!("schedule {id}: {e}");
    }
  }
  format!("published {ok}, failed {failed}, processing {pending}; {checked}")
}

async fn mark_posted(id: i64, post_id: String) -> R<usize> {
  exec(
    "UPDATE schedules SET status = 'posted', external_post_id = ?, posted_at = unixepoch(), \
     error = NULL WHERE id = ?",
    vec![txt(post_id), int(id)],
  )
  .await
}

async fn mark_failed(id: i64, error: String) -> R<usize> {
  exec(
    "UPDATE schedules SET status = 'failed', error = ? WHERE id = ?",
    vec![txt(error), int(id)],
  )
  .await
}

/// Resolves TikTok posts from earlier runs that were still processing.
async fn check_pending_tiktok(st: &Settings, start: i64) -> String {
  let pending = match rows(
    "SELECT s.id, s.external_post_id, COALESCE(a.access_token, ''), s.attempted_at, a.id, \
     COALESCE(a.refresh_token, ''), COALESCE(a.token_expires, 0), a.customer_id \
     FROM schedules s JOIN social_accounts a ON a.id = s.social_account_id \
     WHERE s.status = 'publishing' AND s.external_post_id IS NOT NULL",
    vec![],
  )
  .await
  {
    Ok(r) => r,
    Err(e) => return format!("pending check failed: {e}"),
  };
  let mut n = 0;
  for r in pending {
    // Leaves time in the job run for claiming due posts.
    if now() - start > BUDGET_SECS / 2 {
      break;
    }
    n += 1;
    let (id, publish_id, mut token, attempted) = (i(r.first()), s(r.get(1)), s(r.get(2)), i(r.get(3)));
    let (account_id, refresh, expires, customer_id) = (i(r.get(4)), s(r.get(5)), i(r.get(6)), i(r.get(7)));
    if expires > 0 && expires < now() + 300 && !refresh.is_empty() {
      match refresh_tiktok(st, customer_id, account_id, &refresh).await {
        Ok(t) => token = t,
        Err(e) => log::warn!("TikTok token refresh for schedule {id}: {e}"),
      }
    }
    let update = match tiktok_status(st, &token, &publish_id).await {
      Ok(TikTokStatus::Done) => resolve_pending(id, &publish_id, "posted", None).await,
      Ok(TikTokStatus::Failed(e)) => resolve_pending(id, &publish_id, "failed", Some(e)).await,
      Ok(TikTokStatus::Processing) | Err(_) if attempted < now() - 86400 => {
        let e = "TikTok did not finish processing the video within a day".to_string();
        resolve_pending(id, &publish_id, "failed", Some(e)).await
      }
      Ok(TikTokStatus::Processing) => Ok(0),
      Err(e) => {
        log::warn!("TikTok status for schedule {id}: {e}");
        Ok(0)
      }
    };
    if let Err(e) = update {
      log::warn!("schedule {id}: {e}");
    }
  }
  format!("{n} pending TikTok post(s) checked")
}

/// Settles a processing TikTok post unless it was retried with a new upload meanwhile.
async fn resolve_pending(id: i64, publish_id: &str, status: &str, error: Option<String>) -> R<usize> {
  exec(
    "UPDATE schedules SET status = ?, error = ?, \
     posted_at = CASE WHEN ? = 'posted' THEN unixepoch() END \
     WHERE id = ? AND status = 'publishing' AND external_post_id = ?",
    vec![
      txt(status),
      error.map(txt).unwrap_or(Value::Null),
      txt(status),
      int(id),
      txt(publish_id),
    ],
  )
  .await
}

struct Post {
  caption: String,
  kind: String,
  text_output: String,
  file: String,
  content_id: i64,
  platform: String,
  target: String,
  token: String,
  account_id: i64,
  customer_id: i64,
  refresh_token: String,
  token_expires: i64,
}

async fn publish_one(st: &Settings, id: i64) -> R<Outcome> {
  let r = rows(
    "SELECT s.caption, c.kind, COALESCE(c.text_output, ''), COALESCE(c.file, ''), c.id, a.platform, \
     COALESCE(a.external_id, ''), COALESCE(a.access_token, ''), a.id, COALESCE(a.refresh_token, ''), \
     COALESCE(a.token_expires, 0), a.customer_id \
     FROM schedules s JOIN contents c ON c.id = s.content_id \
     JOIN social_accounts a ON a.id = s.social_account_id \
     WHERE s.id = ? AND c.agency_id = s.agency_id AND a.agency_id = s.agency_id \
     AND (c.customer_id IS NULL OR c.customer_id = a.customer_id)",
    vec![int(id)],
  )
  .await?;
  let r = r
    .into_iter()
    .next()
    .ok_or("Content or social account no longer exists, or the account belongs to another customer")?;
  let mut p = Post {
    caption: s(r.first()),
    kind: s(r.get(1)),
    text_output: s(r.get(2)),
    file: s(r.get(3)),
    content_id: i(r.get(4)),
    platform: s(r.get(5)),
    target: s(r.get(6)),
    token: s(r.get(7)),
    account_id: i(r.get(8)),
    refresh_token: s(r.get(9)),
    token_expires: i(r.get(10)),
    customer_id: i(r.get(11)),
  };
  if p.token.is_empty() || (p.target.is_empty() && p.platform != "tiktok") {
    return Err("Social account is missing its ID or access token".into());
  }
  match p.platform.as_str() {
    "facebook" => facebook(st, &p).await.map(Outcome::Posted),
    "instagram" => instagram(st, &p).await.map(Outcome::Posted),
    "tiktok" => tiktok(st, &mut p).await,
    other => Err(format!("Unsupported platform {other}")),
  }
}

fn message(p: &Post) -> String {
  let mut parts = vec![];
  if !p.caption.trim().is_empty() {
    parts.push(p.caption.trim().to_string());
  }
  if p.kind == "text" && !p.text_output.trim().is_empty() {
    parts.push(p.text_output.trim().to_string());
  }
  parts.join("\n\n")
}

/// Reads an uploaded file from TrailBase's object store (mounted via --runtime-root-fs).
fn load_media(file_json: &str) -> R<(Vec<u8>, String, String)> {
  let f: Json = serde_json::from_str(file_json).map_err(|_| "Content has no media file")?;
  let id = f["id"].as_str().unwrap_or_default();
  if id.is_empty() || !id.chars().all(|c| c.is_ascii_alphanumeric() || c == '-') {
    return Err("Content has an invalid media file id".into());
  }
  let bytes = trailbase_wasm::fs::read_file(format!("/{id}")).map_err(|e| {
    format!("Cannot read media file {id} ({e}); start TrailBase with --runtime-root-fs <traildepot>/uploads")
  })?;
  let ct = f["content_type"]
    .as_str()
    .or(f["mime_type"].as_str())
    .unwrap_or("application/octet-stream")
    .to_string();
  let name = f["filename"].as_str().unwrap_or("media").to_string();
  Ok((bytes, ct, name))
}

pub fn media_url(st: &Settings, content_id: i64) -> String {
  let sig = hmac_hex(st.media_secret.as_bytes(), content_id.to_string().as_bytes());
  format!("{}/api/agency/media/{content_id}/{sig}", st.public_url)
}

fn post_id(v: &Json) -> String {
  v["post_id"]
    .as_str()
    .or(v["id"].as_str())
    .unwrap_or_default()
    .to_string()
}

async fn facebook(st: &Settings, p: &Post) -> R<String> {
  let text = message(p);
  if p.kind == "text" {
    let url = format!("{}/{}/feed", st.graph, p.target);
    let v = net::post_form(&url, &[("message", &text), ("access_token", &p.token)])
      .await?
      .json()?;
    return Ok(post_id(&v));
  }
  let (bytes, ct, name) = load_media(&p.file)?;
  let video = p.kind == "video";
  // Meta takes Page video uploads on graph-video.facebook.com.
  let host = if video {
    st.graph
      .replacen("://graph.facebook.com", "://graph-video.facebook.com", 1)
  } else {
    st.graph.clone()
  };
  let url = format!("{}/{}/{}", host, p.target, if video { "videos" } else { "photos" });
  let caption_field = if video { "description" } else { "caption" };
  let (mct, body) = net::multipart(
    &[("access_token", &p.token), (caption_field, &text)],
    "source",
    &name,
    &ct,
    &bytes,
  );
  let v = net::send(Method::POST, &url, &[("content-type", mct)], body)
    .await?
    .json()?;
  Ok(post_id(&v))
}

async fn instagram(st: &Settings, p: &Post) -> R<String> {
  if p.kind == "text" {
    return Err("Instagram posts need an image or a video".into());
  }
  if st.public_url.is_empty() {
    return Err("Set the public URL in Admin > Platform settings; Instagram downloads media from it".into());
  }
  let mut media = media_url(st, p.content_id);
  // Instagram only accepts JPEG photos; other formats are converted when Instagram fetches them.
  if p.kind != "video" && !is_jpeg(&p.file) {
    media.push_str("/jpeg");
  }
  let caption = message(p);
  let url = format!("{}/{}/media", st.graph, p.target);
  let mut fields = vec![("caption", caption.as_str()), ("access_token", p.token.as_str())];
  if p.kind == "video" {
    fields.extend([("media_type", "REELS"), ("video_url", media.as_str())]);
  } else {
    fields.push(("image_url", media.as_str()));
  }
  let creation = post_id(&net::post_form(&url, &fields).await?.json()?);
  if creation.is_empty() {
    return Err("Instagram did not return a media container id".into());
  }
  if p.kind == "video" {
    let status_url = format!("{}/{creation}?fields=status_code&access_token={}", st.graph, p.token);
    let mut ready = false;
    for _ in 0..120 {
      let v = net::get(&status_url, &[]).await?.json()?;
      match v["status_code"].as_str().unwrap_or_default() {
        "FINISHED" => {
          ready = true;
          break;
        }
        "ERROR" | "EXPIRED" => {
          return Err(format!("Instagram could not process the video: {v}"));
        }
        _ => {
          Timer::after(Duration::from_secs(5)).wait().await;
        }
      }
    }
    if !ready {
      return Err("Instagram video processing timed out".into());
    }
  }
  let url = format!("{}/{}/media_publish", st.graph, p.target);
  let v = net::post_form(&url, &[("creation_id", &creation), ("access_token", &p.token)])
    .await?
    .json()?;
  Ok(post_id(&v))
}

async fn tiktok(st: &Settings, p: &mut Post) -> R<Outcome> {
  if p.kind != "video" {
    return Err("TikTok accepts video posts only".into());
  }
  if p.token_expires > 0 && p.token_expires < now() + 300 && !p.refresh_token.is_empty() {
    p.token = refresh_tiktok(st, p.customer_id, p.account_id, &p.refresh_token).await?;
  }
  let (bytes, _, _) = load_media(&p.file)?;
  let size = bytes.len();
  if size == 0 {
    return Err("The video file is empty".into());
  }
  // TikTok chunks must be 5-64 MB; the last chunk takes the remainder.
  let chunk = if size <= 64 * MB { size } else { 32 * MB };
  let chunks = (size / chunk).max(1);
  let init = json!({
    "post_info": { "title": message(p), "privacy_level": "SELF_ONLY" },
    "source_info": {
      "source": "FILE_UPLOAD", "video_size": size, "chunk_size": chunk, "total_chunk_count": chunks
    },
  });
  let v = net::send(
    Method::POST,
    &format!("{}/v2/post/publish/video/init/", st.tiktok),
    &[
      ("authorization", format!("Bearer {}", p.token)),
      ("content-type", "application/json; charset=UTF-8".into()),
    ],
    init.to_string().into_bytes(),
  )
  .await?
  .json()?;
  let upload = v["data"]["upload_url"]
    .as_str()
    .ok_or("TikTok did not return an upload URL")?;
  let publish_id = v["data"]["publish_id"].as_str().unwrap_or_default().to_string();
  for n in 0..chunks {
    let start = n * chunk;
    let end = if n + 1 == chunks { size } else { start + chunk };
    let r = net::send(
      Method::PUT,
      upload,
      &[
        ("content-type", "video/mp4".into()),
        (
          "content-range",
          format!("bytes {start}-{}/{size}", end.saturating_sub(1)),
        ),
      ],
      bytes[start..end].to_vec(),
    )
    .await?;
    if r.status >= 300 {
      return Err(format!("TikTok upload failed (HTTP {})", r.status));
    }
  }
  // TikTok processes the upload asynchronously; later job runs keep checking if it takes longer.
  for _ in 0..12 {
    match tiktok_status(st, &p.token, &publish_id).await {
      Ok(TikTokStatus::Done) => return Ok(Outcome::Posted(publish_id)),
      Ok(TikTokStatus::Failed(e)) => return Err(e),
      _ => {
        Timer::after(Duration::from_secs(5)).wait().await;
      }
    }
  }
  Ok(Outcome::Pending(publish_id))
}

enum TikTokStatus {
  Done,
  Processing,
  Failed(String),
}

async fn tiktok_status(st: &Settings, token: &str, publish_id: &str) -> R<TikTokStatus> {
  let v = net::send(
    Method::POST,
    &format!("{}/v2/post/publish/status/fetch/", st.tiktok),
    &[
      ("authorization", format!("Bearer {token}")),
      ("content-type", "application/json; charset=UTF-8".into()),
    ],
    json!({ "publish_id": publish_id }).to_string().into_bytes(),
  )
  .await?
  .json()?;
  Ok(match v["data"]["status"].as_str().unwrap_or_default() {
    "PUBLISH_COMPLETE" | "SEND_TO_USER_INBOX" => TikTokStatus::Done,
    "FAILED" => TikTokStatus::Failed(format!(
      "TikTok rejected the video: {}",
      v["data"]["fail_reason"].as_str().unwrap_or("unknown reason")
    )),
    _ => TikTokStatus::Processing,
  })
}

/// Refreshes an account's TikTok access token, stores it and returns it.
async fn refresh_tiktok(st: &Settings, customer_id: i64, account_id: i64, refresh_token: &str) -> R<String> {
  let apps = customer_apps(customer_id).await?;
  let v = net::post_form(
    &format!("{}/v2/oauth/token/", st.tiktok),
    &[
      ("client_key", &apps.tiktok_client_key),
      ("client_secret", &apps.tiktok_client_secret),
      ("grant_type", "refresh_token"),
      ("refresh_token", refresh_token),
    ],
  )
  .await?
  .json()?;
  let token = v["access_token"]
    .as_str()
    .ok_or("TikTok token refresh failed")?
    .to_string();
  let refresh = v["refresh_token"].as_str().unwrap_or(refresh_token).to_string();
  let expires = now() + v["expires_in"].as_i64().unwrap_or(86400);
  exec(
    "UPDATE social_accounts SET access_token = ?, refresh_token = ?, token_expires = ? WHERE id = ?",
    vec![txt(token.clone()), txt(refresh), int(expires), int(account_id)],
  )
  .await?;
  Ok(token)
}

fn is_jpeg(file_json: &str) -> bool {
  let f: Json = serde_json::from_str(file_json).unwrap_or_default();
  let ct = f["content_type"].as_str().or(f["mime_type"].as_str()).unwrap_or_default();
  ct.eq_ignore_ascii_case("image/jpeg") || ct.eq_ignore_ascii_case("image/jpg")
}

/// Re-encodes PNG, WebP or GIF as JPEG, flattening transparency onto white.
pub fn to_jpeg(bytes: &[u8]) -> R<Vec<u8>> {
  let img = image::load_from_memory(bytes).map_err(|e| format!("Cannot read the image: {e}"))?;
  let rgba = img.to_rgba8();
  let flat = image::RgbImage::from_fn(rgba.width(), rgba.height(), |x, y| {
    let p = rgba.get_pixel(x, y).0;
    let a = p[3] as u32;
    let mix = |c: u8| ((c as u32 * a + 255 * (255 - a)) / 255) as u8;
    image::Rgb([mix(p[0]), mix(p[1]), mix(p[2])])
  });
  let mut out = Vec::new();
  image::codecs::jpeg::JpegEncoder::new_with_quality(&mut out, 92)
    .encode_image(&flat)
    .map_err(|e| format!("Cannot encode JPEG: {e}"))?;
  Ok(out)
}

/// Same as `media`, but always answers with a JPEG (for Instagram).
pub async fn media_jpeg(req: Request) -> Result<http::Response<Body>, HttpError> {
  serve_media(req, true).await
}

/// Serves a content file at a signed URL so Instagram can download it.
pub async fn media(req: Request) -> Result<http::Response<Body>, HttpError> {
  serve_media(req, false).await
}

async fn serve_media(req: Request, jpeg: bool) -> Result<http::Response<Body>, HttpError> {
  let not_found = || HttpError::status(StatusCode::NOT_FOUND);
  let id: i64 = req
    .path_param("id")
    .and_then(|v| v.parse().ok())
    .ok_or_else(not_found)?;
  let sig = req.path_param("sig").unwrap_or_default();
  let st = settings().await.map_err(internal)?;
  if !hmac_verify(st.media_secret.as_bytes(), id.to_string().as_bytes(), sig) {
    return Err(not_found());
  }
  let r = rows(
    "SELECT COALESCE(file, '') FROM contents WHERE id = ?",
    vec![Value::Integer(id)],
  )
  .await
  .map_err(internal)?;
  let file = s(r.first().and_then(|r| r.first()));
  let (mut bytes, mut ct, _) = load_media(&file).map_err(|e| http_err(StatusCode::NOT_FOUND, e))?;
  if jpeg && !is_jpeg(&file) {
    if !ct.starts_with("image/") {
      return Err(http_err(StatusCode::UNSUPPORTED_MEDIA_TYPE, "only images convert to JPEG"));
    }
    bytes = to_jpeg(&bytes).map_err(|e| http_err(StatusCode::UNPROCESSABLE_ENTITY, e))?;
    ct = "image/jpeg".to_string();
  }
  http::Response::builder()
    .header("content-type", ct)
    .header("cache-control", "public, max-age=3600")
    .body(Body::from(bytes))
    .map_err(internal)
}

#[cfg(test)]
mod jpeg_tests {
  use super::*;

  #[test]
  fn converts_transparent_png_to_jpeg() {
    let img = image::RgbaImage::from_pixel(4, 3, image::Rgba([10, 20, 200, 0]));
    let mut png = std::io::Cursor::new(Vec::new());
    img.write_to(&mut png, image::ImageFormat::Png).unwrap();
    let jpg = to_jpeg(png.get_ref()).unwrap();
    assert_eq!(&jpg[..3], &[0xFF, 0xD8, 0xFF]);
    let back = image::load_from_memory(&jpg).unwrap().to_rgb8();
    assert_eq!((back.width(), back.height()), (4, 3));
    assert!(back.get_pixel(0, 0).0.iter().all(|c| *c > 240), "transparent pixels become white");
  }

  #[test]
  fn detects_jpeg_files() {
    assert!(is_jpeg(r#"{"content_type":"image/jpeg"}"#));
    assert!(!is_jpeg(r#"{"content_type":"image/png"}"#));
    assert!(!is_jpeg("not json"));
  }
}
