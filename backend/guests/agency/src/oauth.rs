//! "Connect account" OAuth flows for Facebook/Instagram and TikTok.
use base64::prelude::*;
use serde_json::{Value as Json, json};
use sha2::{Digest, Sha256};
use trailbase_wasm::db::Value;
use trailbase_wasm::http::{Html, HttpError, Json as JsonResp, Request, StatusCode};

use crate::net::{self, random_bytes};
use crate::util::{
    CustomerApps, R, Settings, customer_apps, exec, http_err, i, int, internal, now, rows,
    settings, txt,
};

const FACEBOOK_DIALOG: &str = "https://www.facebook.com/v21.0/dialog/oauth";
const FACEBOOK_SCOPES: &str = "pages_show_list,pages_manage_posts,pages_read_engagement,\
business_management,instagram_basic,instagram_content_publish";
const TIKTOK_AUTHORIZE: &str = "https://www.tiktok.com/v2/auth/authorize/";
const TIKTOK_SCOPES: &str = "user.info.basic,video.publish,video.upload";
const STATE_TTL: i64 = 900;

/// Instagram business accounts are linked through Facebook pages, so both use one flow.
fn flow(platform: &str) -> Option<&'static str> {
    match platform {
        "facebook" | "instagram" => Some("facebook"),
        "tiktok" => Some("tiktok"),
        _ => None,
    }
}

fn redirect_uri(st: &Settings, flow: &str) -> String {
    format!("{}/api/agency/oauth/{flow}/callback", st.public_url)
}

/// POST /api/agency/oauth/{platform}/start {"agency_id": 1} -> {"url": "..."} (agency managers only).
pub async fn start(mut req: Request) -> Result<JsonResp<Json>, HttpError> {
    let flow = req
        .path_param("platform")
        .and_then(flow)
        .ok_or_else(|| HttpError::status(StatusCode::NOT_FOUND))?;
    let user = req
        .user()
        .ok_or_else(|| HttpError::status(StatusCode::UNAUTHORIZED))?;
    let uid = BASE64_URL_SAFE_NO_PAD
        .decode(user.id.trim_end_matches('='))
        .map_err(|_| HttpError::status(StatusCode::UNAUTHORIZED))?;
    let body: Json = serde_json::from_slice(
        req.body()
            .contents()
            .await
            .map_err(|_| HttpError::status(StatusCode::BAD_REQUEST))?,
    )
    .map_err(|_| {
        http_err(
            StatusCode::BAD_REQUEST,
            "expected JSON body {\"agency_id\": <id>, \"customer_id\": <id>}",
        )
    })?;
    let agency_id = body["agency_id"]
        .as_i64()
        .ok_or_else(|| http_err(StatusCode::BAD_REQUEST, "agency_id is required"))?;
    let customer_id = body["customer_id"]
        .as_i64()
        .ok_or_else(|| http_err(StatusCode::BAD_REQUEST, "customer_id is required"))?;
    let is_manager = rows(
        "SELECT 1 FROM members WHERE user = ? AND agency_id = ? AND role = 'manager'",
        vec![Value::Blob(uid.clone()), int(agency_id)],
    )
    .await
    .map_err(internal)?;
    if is_manager.is_empty() {
        return Err(http_err(
            StatusCode::FORBIDDEN,
            "only agency managers can connect accounts",
        ));
    }
    let is_customer = rows(
        "SELECT 1 FROM customers WHERE id = ? AND agency_id = ?",
        vec![int(customer_id), int(agency_id)],
    )
    .await
    .map_err(internal)?;
    if is_customer.is_empty() {
        return Err(http_err(
            StatusCode::BAD_REQUEST,
            "unknown customer for this agency",
        ));
    }

    let st = settings().await.map_err(internal)?;
    let apps = customer_apps(customer_id).await.map_err(internal)?;
    if st.public_url.is_empty() {
        return Err(http_err(
            StatusCode::PRECONDITION_FAILED,
            "An admin must set the public URL in Platform settings",
        ));
    }
    let state = hex::encode(random_bytes(24));
    let verifier = hex::encode(random_bytes(32));
    let redirect = redirect_uri(&st, flow);
    let url = match flow {
        "facebook" => {
            if apps.facebook_app_id.is_empty() || apps.facebook_app_secret.is_empty() {
                return Err(http_err(
                    StatusCode::PRECONDITION_FAILED,
                    "Enter this customer's Meta app ID and secret on the Customers page",
                ));
            }
            url::Url::parse_with_params(
                FACEBOOK_DIALOG,
                &[
                    ("client_id", apps.facebook_app_id.as_str()),
                    ("redirect_uri", &redirect),
                    ("state", &state),
                    ("scope", FACEBOOK_SCOPES),
                    ("response_type", "code"),
                ],
            )
        }
        _ => {
            if apps.tiktok_client_key.is_empty() || apps.tiktok_client_secret.is_empty() {
                return Err(http_err(
                    StatusCode::PRECONDITION_FAILED,
                    "Enter this customer's TikTok client key and secret on the Customers page",
                ));
            }
            // TikTok requires PKCE and expects the hex-encoded SHA-256 of the verifier.
            let challenge = hex::encode(Sha256::digest(verifier.as_bytes()));
            url::Url::parse_with_params(
                TIKTOK_AUTHORIZE,
                &[
                    ("client_key", apps.tiktok_client_key.as_str()),
                    ("redirect_uri", &redirect),
                    ("state", &state),
                    ("scope", TIKTOK_SCOPES),
                    ("response_type", "code"),
                    ("code_challenge", &challenge),
                    ("code_challenge_method", "S256"),
                ],
            )
        }
    }
    .map_err(internal)?;

    exec(
        "DELETE FROM oauth_states WHERE created < unixepoch() - ?",
        vec![int(STATE_TTL)],
    )
    .await
    .map_err(internal)?;
    exec(
        "INSERT INTO oauth_states (state, agency_id, customer_id, user, platform, code_verifier) \
     VALUES (?, ?, ?, ?, ?, ?)",
        vec![
            txt(state),
            int(agency_id),
            int(customer_id),
            Value::Blob(uid),
            txt(flow),
            txt(verifier),
        ],
    )
    .await
    .map_err(internal)?;
    Ok(JsonResp(json!({ "url": url.to_string() })))
}

/// GET /api/agency/oauth/{platform}/callback?code=..&state=.. (redirect target of the provider).
pub async fn callback(req: Request) -> Html<String> {
    let st = settings().await;
    let back = st
        .as_ref()
        .map(|s| s.public_url.clone())
        .unwrap_or_default();
    match callback_inner(req, st).await {
        Ok(msg) => page("Account connected", &msg, &back),
        Err(e) => page("Connection failed", &e, &back),
    }
}

async fn callback_inner(req: Request, st: R<Settings>) -> R<String> {
    let st = st?;
    let flow = req
        .path_param("platform")
        .and_then(flow)
        .ok_or("unknown platform")?;
    if let Some(err) = req.query_param("error") {
        return Err(req.query_param("error_description").unwrap_or(err));
    }
    let code = req.query_param("code").ok_or("missing code")?;
    let state = req.query_param("state").ok_or("missing state")?;
    let r = rows(
        "DELETE FROM oauth_states WHERE state = ? AND platform = ? AND created >= unixepoch() - ? \
     RETURNING agency_id, user, code_verifier, customer_id",
        vec![txt(state), txt(flow), int(STATE_TTL)],
    )
    .await?;
    let r = r
        .into_iter()
        .next()
        .ok_or("This connection link expired. Start again from the app.")?;
    let agency_id = i(r.first());
    let user = match r.get(1) {
        Some(Value::Blob(b)) => b.clone(),
        _ => return Err("invalid state".into()),
    };
    let still_manager = rows(
        "SELECT 1 FROM members WHERE user = ? AND agency_id = ? AND role = 'manager'",
        vec![Value::Blob(user.clone()), int(agency_id)],
    )
    .await?;
    if still_manager.is_empty() {
        return Err("Only agency managers can connect accounts.".into());
    }
    // The customer may have been deleted while the provider login was open.
    let customer_id = i(r.get(3));
    let customer = rows(
        "SELECT 1 FROM customers WHERE id = ? AND agency_id = ?",
        vec![int(customer_id), int(agency_id)],
    )
    .await?;
    if customer.is_empty() {
        return Err("This customer no longer exists.".into());
    }
    let owner = Owner {
        agency_id,
        customer_id,
        user,
    };
    let apps = customer_apps(customer_id).await?;
    let redirect = redirect_uri(&st, flow);
    if flow == "facebook" {
        facebook(&st, &apps, &owner, &code, &redirect).await
    } else {
        let verifier = match r.get(2) {
            Some(Value::Text(v)) => v.clone(),
            _ => String::new(),
        };
        tiktok(&st, &apps, &owner, &code, &redirect, &verifier).await
    }
}

/// Agency customer that connected accounts belong to, and the manager who connected them.
struct Owner {
    agency_id: i64,
    customer_id: i64,
    user: Vec<u8>,
}

async fn facebook(
    st: &Settings,
    apps: &CustomerApps,
    owner: &Owner,
    code: &str,
    redirect: &str,
) -> R<String> {
    let url = url::Url::parse_with_params(
        &format!("{}/oauth/access_token", st.graph),
        &[
            ("client_id", apps.facebook_app_id.as_str()),
            ("client_secret", &apps.facebook_app_secret),
            ("redirect_uri", redirect),
            ("code", code),
        ],
    )
    .map_err(|e| e.to_string())?;
    let short = net::get(url.as_str(), &[]).await?.json()?;
    let short = short["access_token"]
        .as_str()
        .ok_or("Facebook returned no access token")?;
    // Long-lived user token, so the derived page tokens do not expire.
    let url = url::Url::parse_with_params(
        &format!("{}/oauth/access_token", st.graph),
        &[
            ("grant_type", "fb_exchange_token"),
            ("client_id", apps.facebook_app_id.as_str()),
            ("client_secret", &apps.facebook_app_secret),
            ("fb_exchange_token", short),
        ],
    )
    .map_err(|e| e.to_string())?;
    let long = net::get(url.as_str(), &[]).await?.json()?;
    let token = long["access_token"].as_str().unwrap_or(short);
    let url = url::Url::parse_with_params(
        &format!("{}/me/accounts", st.graph),
        &[
            (
                "fields",
                "id,name,access_token,instagram_business_account{id,username}",
            ),
            ("limit", "100"),
            ("access_token", token),
        ],
    )
    .map_err(|e| e.to_string())?;
    let pages = net::get(url.as_str(), &[]).await?.json()?;
    let (mut fb, mut ig) = (0, 0);
    for p in pages["data"].as_array().cloned().unwrap_or_default() {
        let (id, name, page_token) = (str(&p["id"]), str(&p["name"]), str(&p["access_token"]));
        if id.is_empty() || page_token.is_empty() {
            continue;
        }
        upsert(owner, "facebook", &name, &id, &page_token, None, None).await?;
        fb += 1;
        let insta = &p["instagram_business_account"];
        let ig_id = str(&insta["id"]);
        if !ig_id.is_empty() {
            let ig_name = insta["username"]
                .as_str()
                .map(|u| format!("@{u}"))
                .unwrap_or(name.clone());
            upsert(
                owner,
                "instagram",
                &ig_name,
                &ig_id,
                &page_token,
                None,
                None,
            )
            .await?;
            ig += 1;
        }
    }
    if fb == 0 {
        return Err(
            "No Facebook pages were shared. Reconnect and select at least one page.".into(),
        );
    }
    Ok(format!(
        "Connected {fb} Facebook page(s) and {ig} Instagram account(s)."
    ))
}

async fn tiktok(
    st: &Settings,
    apps: &CustomerApps,
    owner: &Owner,
    code: &str,
    redirect: &str,
    verifier: &str,
) -> R<String> {
    let v = net::post_form(
        &format!("{}/v2/oauth/token/", st.tiktok),
        &[
            ("client_key", &apps.tiktok_client_key),
            ("client_secret", &apps.tiktok_client_secret),
            ("code", code),
            ("grant_type", "authorization_code"),
            ("redirect_uri", redirect),
            ("code_verifier", verifier),
        ],
    )
    .await?
    .json()?;
    let token = v["access_token"]
        .as_str()
        .ok_or("TikTok returned no access token")?;
    let open_id = str(&v["open_id"]);
    let refresh = str(&v["refresh_token"]);
    let expires = now() + v["expires_in"].as_i64().unwrap_or(86400);
    let info = net::get(
        &format!("{}/v2/user/info/?fields=display_name", st.tiktok),
        &[("authorization", format!("Bearer {token}"))],
    )
    .await
    .and_then(|r| r.json())
    .ok();
    let name = info
        .as_ref()
        .and_then(|v| v["data"]["user"]["display_name"].as_str())
        .unwrap_or("TikTok account")
        .to_string();
    upsert(
        owner,
        "tiktok",
        &name,
        &open_id,
        token,
        Some(&refresh),
        Some(expires),
    )
    .await?;
    Ok(format!("Connected TikTok account {name}."))
}

fn str(v: &Json) -> String {
    v.as_str().map(str::to_string).unwrap_or_else(|| {
        if v.is_null() {
            String::new()
        } else {
            v.to_string()
        }
    })
}

async fn upsert(
    owner: &Owner,
    platform: &str,
    name: &str,
    external_id: &str,
    token: &str,
    refresh: Option<&str>,
    expires: Option<i64>,
) -> R<()> {
    let refresh = refresh.map(txt).unwrap_or(Value::Null);
    let expires = expires.map(int).unwrap_or(Value::Null);
    let existing = rows(
        "SELECT id FROM social_accounts WHERE customer_id = ? AND platform = ? AND external_id = ?",
        vec![int(owner.customer_id), txt(platform), txt(external_id)],
    )
    .await?;
    if let Some(r) = existing.first() {
        exec(
      "UPDATE social_accounts SET account_name = ?, access_token = ?, refresh_token = ?, token_expires = ? \
       WHERE id = ?",
      vec![txt(name), txt(token), refresh, expires, int(i(r.first()))],
    )
    .await?;
    } else {
        exec(
      "INSERT INTO social_accounts (agency_id, customer_id, platform, account_name, external_id, \
       access_token, refresh_token, token_expires, created_by) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
      vec![
        int(owner.agency_id),
        int(owner.customer_id),
        txt(platform),
        txt(name),
        txt(external_id),
        txt(token),
        refresh,
        expires,
        Value::Blob(owner.user.clone()),
      ],
    )
    .await?;
    }
    Ok(())
}

fn page(title: &str, msg: &str, back: &str) -> Html<String> {
    let esc = |t: &str| {
        t.replace('&', "&amp;")
            .replace('<', "&lt;")
            .replace('>', "&gt;")
            .replace('"', "&quot;")
    };
    let link = if back.is_empty() {
        String::new()
    } else {
        format!(
            "<p><a href=\"{}\">Back to Ad Agency Studio</a></p>",
            esc(back)
        )
    };
    Html(format!(
        "<!doctype html><html><head><meta charset=\"utf-8\"><title>{t}</title></head>\
     <body style=\"font-family:sans-serif;max-width:560px;margin:4em auto\"><h2>{t}</h2><p>{m}</p>\
     <p>You can close this tab and refresh the Social accounts page.</p>{link}</body></html>",
        t = esc(title),
        m = esc(msg),
    ))
}
