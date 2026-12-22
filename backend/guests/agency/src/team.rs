//! Artist logins created by a manager, for servers without email verification set up.
use serde_json::{Value as Json, json};
use trailbase_wasm::http::{HttpError, Json as JsonResp, Request, StatusCode};

use crate::util::{auth_json, exec, http_err, int, internal, require_manager, rows, s, txt};

/// Creates a verified login with a temporary password for an artist with a pending invitation
/// to the caller's agency. Existing accounts are never changed.
pub async fn create_artist_login(mut req: Request) -> Result<JsonResp<Json>, HttpError> {
  let (uid, body) = auth_json(&mut req).await?;
  let agency_id = body["agency_id"]
    .as_i64()
    .ok_or_else(|| http_err(StatusCode::BAD_REQUEST, "agency_id is required"))?;
  require_manager(&uid, agency_id).await?;
  let email = body["email"].as_str().unwrap_or_default().trim().to_string();
  let password = body["password"].as_str().unwrap_or_default();
  let len = password.chars().count();
  if !(8..=128).contains(&len) {
    return Err(http_err(StatusCode::BAD_REQUEST, "The password must be 8 to 128 characters."));
  }
  // The login uses the invitation's exact email so accepting the invitation matches it.
  let invite = rows(
    "SELECT email FROM invites WHERE agency_id = ? AND email = ? COLLATE NOCASE AND role = 'artist' AND accepted = 0 LIMIT 1",
    vec![int(agency_id), txt(email)],
  )
  .await
  .map_err(internal)?;
  let Some(email) = invite.first().map(|r| s(r.first())) else {
    return Err(http_err(StatusCode::NOT_FOUND, "Invite the artist first; there is no pending invitation for this email."));
  };
  // A login whose password the manager knows must not be able to accept any other invitation.
  let other = rows(
    "SELECT 1 FROM invites WHERE email = ? COLLATE NOCASE AND accepted = 0 AND (agency_id != ? OR role != 'artist') LIMIT 1",
    vec![txt(email.clone()), int(agency_id)],
  )
  .await
  .map_err(internal)?;
  if !other.is_empty() {
    return Err(http_err(
      StatusCode::CONFLICT,
      "This email has another pending invitation. The artist must sign up with their own password instead.",
    ));
  }
  let existing = rows("SELECT 1 FROM _user WHERE email = ?", vec![txt(email.clone())])
    .await
    .map_err(internal)?;
  if !existing.is_empty() {
    return Err(http_err(
      StatusCode::CONFLICT,
      "This email already has an account. The artist signs in with their own password and accepts the invitation.",
    ));
  }
  // An unfinished self sign-up for the address would otherwise linger beside the new login.
  exec(
    "DELETE FROM _user WHERE email IS NULL AND unverified_email = ?",
    vec![txt(email.clone())],
  )
  .await
  .map_err(internal)?;
  exec(
    "INSERT INTO _user (email, password_hash) VALUES (?, hash_password(?))",
    vec![txt(email), txt(password)],
  )
  .await
  .map_err(internal)?;
  Ok(JsonResp(json!({ "ok": true })))
}
