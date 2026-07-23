//! HTTP handlers for the public client API.

use axum::body::Body;
use axum::extract::{Path, Query, State};
use axum::http::{header, HeaderValue, StatusCode};
use axum::response::sse::{Event, KeepAlive, Sse};
use axum::response::{IntoResponse, Redirect, Response};
use axum::Json;
use futures::stream::Stream;
use futures::StreamExt;
use ksefolio_domain::{Direction, Role};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::postgres::PgListener;
use uuid::Uuid;

use crate::context::{OrgContext, UserContext};
use crate::oidc::{build_provider_authorize_url, OidcError};
use crate::problem::Problem;
use crate::AppState;

const SERVER_VERSION: &str = env!("CARGO_PKG_VERSION");

// ---- Auth -------------------------------------------------------------------

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TokenRequest {
    #[serde(default)]
    grant_type: Option<String>,
    refresh_token: Option<String>,
    enrollment_token: Option<String>,
    /// Application authorization code from the OIDC callback redirect.
    code: Option<String>,
    code_verifier: Option<String>,
    redirect_uri: Option<String>,
    platform: Option<String>,
    app_version: Option<String>,
    os_version: Option<String>,
}

pub async fn token(
    State(state): State<AppState>,
    Json(request): Json<TokenRequest>,
) -> Result<Json<Value>, Problem> {
    let grant = request
        .grant_type
        .as_deref()
        .unwrap_or(if request.enrollment_token.is_some() {
            "enrollment_token"
        } else if request.code.is_some() {
            "authorization_code"
        } else {
            "refresh_token"
        });

    let issued = match grant {
        "refresh_token" => {
            let refresh_token = request.refresh_token.as_deref().ok_or_else(|| {
                Problem::new(
                    StatusCode::BAD_REQUEST,
                    "invalidRequest",
                    "refreshToken is required",
                )
            })?;
            state.db.refresh_session(refresh_token).await?
        }
        "enrollment_token" => {
            let enrollment = request.enrollment_token.as_deref().ok_or_else(|| {
                Problem::new(
                    StatusCode::BAD_REQUEST,
                    "invalidRequest",
                    "enrollmentToken is required",
                )
            })?;
            let platform = match request.platform.as_deref() {
                Some(platform @ ("ios" | "macos")) => platform,
                _ => {
                    return Err(Problem::new(
                        StatusCode::BAD_REQUEST,
                        "invalidRequest",
                        "platform must be ios or macos",
                    ))
                }
            };
            state
                .db
                .enroll_device(
                    enrollment,
                    platform,
                    request.app_version.as_deref(),
                    request.os_version.as_deref(),
                )
                .await?
        }
        "authorization_code" => {
            let code = request.code.as_deref().ok_or_else(|| {
                Problem::new(
                    StatusCode::BAD_REQUEST,
                    "invalidRequest",
                    "code is required",
                )
            })?;
            let verifier = request.code_verifier.as_deref().ok_or_else(|| {
                Problem::new(
                    StatusCode::BAD_REQUEST,
                    "invalidRequest",
                    "codeVerifier is required",
                )
            })?;
            let redirect_uri = request.redirect_uri.as_deref().ok_or_else(|| {
                Problem::new(
                    StatusCode::BAD_REQUEST,
                    "invalidRequest",
                    "redirectUri is required",
                )
            })?;
            if !state.identity.allows_redirect(redirect_uri) {
                return Err(Problem::new(
                    StatusCode::BAD_REQUEST,
                    "invalidRequest",
                    "redirectUri is not allowed",
                ));
            }
            let (user_id, platform) = state
                .db
                .consume_oidc_app_code(code, verifier, redirect_uri)
                .await?;
            state
                .db
                .issue_session_for_user(
                    user_id,
                    &platform,
                    request.app_version.as_deref(),
                    request.os_version.as_deref(),
                )
                .await?
        }
        _ => {
            return Err(Problem::new(
                StatusCode::BAD_REQUEST,
                "invalidRequest",
                "Unsupported grantType",
            ))
        }
    };

    Ok(Json(json!({
        "accessToken": issued.access_token,
        "expiresIn": issued.expires_in,
        "refreshToken": issued.refresh_token,
        "deviceSessionID": issued.device_session_id.to_string(),
    })))
}

// ---- OIDC authorize / callback / sessions ----------------------------------

#[derive(Deserialize)]
pub struct AuthorizeQuery {
    redirect_uri: String,
    code_challenge: String,
    #[serde(default = "default_s256")]
    code_challenge_method: String,
    state: String,
    nonce: Option<String>,
    platform: String,
}

fn default_s256() -> String {
    "S256".into()
}

pub async fn auth_authorize(
    State(state): State<AppState>,
    Query(query): Query<AuthorizeQuery>,
) -> Result<Response, Problem> {
    if !state.identity.auth_configured() {
        return Err(Problem::new(
            StatusCode::SERVICE_UNAVAILABLE,
            "oidcNotConfigured",
            "OIDC or development identity is not configured",
        ));
    }
    if !state.identity.allows_redirect(&query.redirect_uri) {
        return Err(Problem::new(
            StatusCode::BAD_REQUEST,
            "invalidRequest",
            "redirect_uri is not allowed",
        ));
    }
    if query.code_challenge_method != "S256" {
        return Err(Problem::new(
            StatusCode::BAD_REQUEST,
            "invalidRequest",
            "code_challenge_method must be S256",
        ));
    }
    let platform = match query.platform.as_str() {
        "ios" | "macos" => query.platform.as_str(),
        _ => {
            return Err(Problem::new(
                StatusCode::BAD_REQUEST,
                "invalidRequest",
                "platform must be ios or macos",
            ))
        }
    };

    let login_id = state
        .db
        .create_oidc_login(
            &query.state,
            &query.code_challenge,
            &query.code_challenge_method,
            &query.redirect_uri,
            query.nonce.as_deref(),
            platform,
        )
        .await?;

    if let Some(provider) = &state.identity.oidc {
        let discovery = state
            .oidc
            .discover(&provider.issuer)
            .await
            .map_err(oidc_problem)?;
        let url = build_provider_authorize_url(
            &discovery,
            provider,
            &state.identity,
            login_id,
            &query.code_challenge,
            query.nonce.as_deref(),
        );
        return Ok(Redirect::temporary(&url).into_response());
    }

    // Development identity: bounce through a simple complete endpoint.
    let url = format!(
        "{}/v1/auth/dev/complete?login_id={login_id}&subject=dev-user",
        state.identity.public_base_url
    );
    Ok(Redirect::temporary(&url).into_response())
}

#[derive(Deserialize)]
pub struct CallbackQuery {
    code: Option<String>,
    state: Option<String>,
    error: Option<String>,
    error_description: Option<String>,
}

pub async fn auth_callback(
    State(state): State<AppState>,
    Query(query): Query<CallbackQuery>,
) -> Result<Response, Problem> {
    if let Some(error) = query.error {
        return Err(Problem::new(
            StatusCode::BAD_REQUEST,
            "oidcProviderError",
            query.error_description.unwrap_or(error),
        ));
    }
    let provider = state.identity.oidc.as_ref().ok_or_else(|| {
        Problem::new(
            StatusCode::SERVICE_UNAVAILABLE,
            "oidcNotConfigured",
            "OIDC provider is not configured",
        )
    })?;
    let code = query.code.as_deref().ok_or_else(|| {
        Problem::new(
            StatusCode::BAD_REQUEST,
            "invalidRequest",
            "code is required",
        )
    })?;
    let login_id: Uuid = query
        .state
        .as_deref()
        .ok_or_else(|| {
            Problem::new(
                StatusCode::BAD_REQUEST,
                "invalidRequest",
                "state is required",
            )
        })?
        .parse()
        .map_err(|_| {
            Problem::new(
                StatusCode::BAD_REQUEST,
                "invalidRequest",
                "state is invalid",
            )
        })?;

    let login = state.db.oidc_login(login_id).await?;
    let discovery = state
        .oidc
        .discover(&provider.issuer)
        .await
        .map_err(oidc_problem)?;
    let (access_token, id_token) = state
        .oidc
        .exchange_code(provider, &discovery, code, &state.identity.callback_url())
        .await
        .map_err(oidc_problem)?;
    let identity = state
        .oidc
        .resolve_subject(
            provider,
            &discovery,
            &access_token,
            id_token.as_deref(),
            login.nonce.as_deref(),
        )
        .await
        .map_err(oidc_problem)?;

    let user_id = state
        .db
        .create_user(&identity.subject, &identity.display_name)
        .await?;
    if let Some(email) = identity.email.as_deref() {
        let _ = sqlx::query("update users set email = $2 where id = $1")
            .bind(user_id)
            .bind(email)
            .execute(state.db.pool())
            .await;
    }

    redirect_with_app_code(&state, login_id, user_id, &login.client_state).await
}

#[derive(Deserialize)]
pub struct DevCompleteQuery {
    login_id: Uuid,
    #[serde(default = "default_dev_subject")]
    subject: String,
    display_name: Option<String>,
}

fn default_dev_subject() -> String {
    "dev-user".into()
}

pub async fn auth_dev_complete(
    State(state): State<AppState>,
    Query(query): Query<DevCompleteQuery>,
) -> Result<Response, Problem> {
    if !state.identity.dev_identity {
        return Err(Problem::new(
            StatusCode::NOT_FOUND,
            "notFound",
            "Development identity is disabled",
        ));
    }
    let login = state.db.oidc_login(query.login_id).await?;
    let display = query.display_name.unwrap_or_else(|| query.subject.clone());
    let user_id = state.db.create_user(&query.subject, &display).await?;
    redirect_with_app_code(&state, query.login_id, user_id, &login.client_state).await
}

async fn redirect_with_app_code(
    state: &AppState,
    login_id: Uuid,
    user_id: Uuid,
    client_state: &str,
) -> Result<Response, Problem> {
    let (app_code, login) = state.db.complete_oidc_login(login_id, user_id).await?;
    let mut url = reqwest::Url::parse(&login.redirect_uri).map_err(|_| {
        Problem::new(
            StatusCode::BAD_REQUEST,
            "invalidRequest",
            "stored redirect_uri is invalid",
        )
    })?;
    {
        let mut q = url.query_pairs_mut();
        q.append_pair("code", &app_code);
        q.append_pair("state", client_state);
    }
    Ok(Redirect::temporary(url.as_str()).into_response())
}

pub async fn list_sessions(
    State(state): State<AppState>,
    context: UserContext,
) -> Result<Json<Value>, Problem> {
    let sessions = state.db.list_device_sessions(context.user_id).await?;
    let items: Vec<Value> = sessions
        .into_iter()
        .map(|session| {
            json!({
                "id": session.id.to_string(),
                "platform": session.platform,
                "createdAt": session.created_at.to_rfc3339(),
                "revokedAt": session.revoked_at.map(|t| t.to_rfc3339()),
                "current": session.id == context.device_session_id,
            })
        })
        .collect();
    Ok(Json(json!({ "sessions": items })))
}

pub async fn revoke_session(
    State(state): State<AppState>,
    context: UserContext,
    Path(session_id): Path<Uuid>,
) -> Result<StatusCode, Problem> {
    state
        .db
        .revoke_device(context.user_id, session_id, None, Some(context.user_id))
        .await?;
    Ok(StatusCode::NO_CONTENT)
}

fn oidc_problem(error: OidcError) -> Problem {
    match error {
        OidcError::RedirectRefused => Problem::new(
            StatusCode::BAD_GATEWAY,
            "oidcRedirectRefused",
            "OIDC discovery or token endpoint attempted a redirect",
        ),
        OidcError::NotConfigured => Problem::new(
            StatusCode::SERVICE_UNAVAILABLE,
            "oidcNotConfigured",
            "OIDC provider is not configured",
        ),
        OidcError::IdToken(message) => {
            Problem::new(StatusCode::BAD_GATEWAY, "oidcIdTokenInvalid", message)
        }
        other => {
            tracing::warn!(error = %other, "oidc failure");
            Problem::new(
                StatusCode::BAD_GATEWAY,
                "oidcUpstreamError",
                "OIDC provider request failed",
            )
        }
    }
}

// ---- Client sync ---------------------------------------------------------

pub async fn bootstrap(
    State(state): State<AppState>,
    context: OrgContext,
) -> Result<Json<Value>, Problem> {
    let policy = state.db.client_policy(context.organization_id).await?;
    let feed = state
        .db
        .change_feed(context.organization_id, None, 0)
        .await?;
    let invoices = state
        .db
        .list_invoices(context.organization_id, None, 100, None)
        .await?;

    let organizations: Vec<Value> = context
        .memberships
        .iter()
        .map(|membership| {
            json!({
                "id": membership.organization_id.to_string(),
                "name": membership.organization_name,
                "nip": membership.organization_nip,
            })
        })
        .collect();

    Ok(Json(json!({
        "changeCursor": feed.high_water_mark,
        "organizations": organizations,
        "capabilities": context.role.capabilities(),
        "policy": policy,
        "server": {
            "version": SERVER_VERSION,
            "minimumClientVersion": "0.1.0",
            "openAPIHash": state.openapi_hash,
        },
        "invoices": invoices.invoices,
    })))
}

#[derive(Deserialize)]
pub struct ChangesQuery {
    cursor: Option<String>,
    limit: Option<i64>,
}

pub async fn changes(
    State(state): State<AppState>,
    context: OrgContext,
    Query(query): Query<ChangesQuery>,
) -> Result<Json<Value>, Problem> {
    let limit = query.limit.unwrap_or(200).clamp(1, 1000);
    let page = state
        .db
        .change_feed(context.organization_id, query.cursor.as_deref(), limit)
        .await?;

    let changes: Vec<Value> = page
        .changes
        .into_iter()
        .map(|change| {
            json!({
                "sequence": change.sequence,
                "resourceType": change.resource_type,
                "resourceID": change.resource_id,
                "operation": change.operation,
                "resourceVersion": change.resource_version,
                "payload": change.payload,
            })
        })
        .collect();

    Ok(Json(json!({
        "changes": changes,
        "nextCursor": page.next_cursor,
        "highWaterMark": page.high_water_mark,
    })))
}

/// SSE wake-up hints driven by PostgreSQL NOTIFY from the change triggers.
/// Payloads are opaque event identifiers only.
pub async fn events(
    State(state): State<AppState>,
    context: OrgContext,
) -> Result<Sse<impl Stream<Item = Result<Event, axum::Error>>>, Problem> {
    let shutdown = state.shutdown.clone();
    let mut listener = PgListener::connect_with(state.db.pool())
        .await
        .map_err(ksefolio_persistence::PersistenceError::from)?;
    listener
        .listen("ksef_changes")
        .await
        .map_err(ksefolio_persistence::PersistenceError::from)?;

    let organization = context.organization_id.to_string();
    let stream = futures::stream::unfold(
        (listener, organization),
        |(mut listener, organization)| async move {
            loop {
                match listener.recv().await {
                    Ok(notification) if notification.payload() == organization => {
                        let event = Event::default()
                            .event("hint")
                            .data(json!({ "eventID": Uuid::new_v4().to_string() }).to_string());
                        return Some((Ok(event), (listener, organization)));
                    }
                    Ok(_) => continue,
                    Err(error) => {
                        return Some((Err(axum::Error::new(error)), (listener, organization)))
                    }
                }
            }
        },
    );
    let stream = end_stream_on_shutdown(stream, shutdown);
    Ok(Sse::new(stream).keep_alive(KeepAlive::default()))
}

fn end_stream_on_shutdown<S>(
    stream: S,
    shutdown: crate::ShutdownToken,
) -> impl Stream<Item = S::Item>
where
    S: Stream + Send + 'static,
    S::Item: Send + 'static,
{
    futures::stream::unfold(
        (Box::pin(stream), shutdown),
        |(mut stream, shutdown)| async move {
            tokio::select! {
                _ = shutdown.cancelled() => None,
                item = stream.next() => {
                    item.map(|item| (item, (stream, shutdown)))
                }
            }
        },
    )
}

// ---- Policy, devices, invoices ---------------------------------------------

pub async fn client_policy(
    State(state): State<AppState>,
    context: OrgContext,
) -> Result<Json<Value>, Problem> {
    Ok(Json(state.db.client_policy(context.organization_id).await?))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ClientPolicyUpdateRequest {
    ai_policy: Option<String>,
    spotlight_indexing_allowed: Option<bool>,
    cache_retention_days: Option<i32>,
    notification_preview_allowed: Option<bool>,
    require_local_auth_for_sensitive_actions: Option<bool>,
}

fn require_policy_manage(context: &OrgContext) -> Result<(), Problem> {
    if context
        .role
        .capabilities()
        .contains(&"client_policy.manage")
    {
        Ok(())
    } else {
        Err(Problem::new(
            StatusCode::FORBIDDEN,
            "notAuthorized",
            "Capability client_policy.manage required",
        ))
    }
}

pub async fn update_client_policy(
    State(state): State<AppState>,
    context: OrgContext,
    Json(request): Json<ClientPolicyUpdateRequest>,
) -> Result<Json<Value>, Problem> {
    require_policy_manage(&context)?;
    Ok(Json(
        state
            .db
            .update_client_policy(
                context.organization_id,
                Some(context.user_id),
                request.ai_policy.as_deref(),
                request.spotlight_indexing_allowed,
                request.cache_retention_days,
                request.notification_preview_allowed,
                request.require_local_auth_for_sensitive_actions,
            )
            .await?,
    ))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DeviceUpdateRequest {
    push_token: Option<String>,
    app_version: Option<String>,
    os_version: Option<String>,
}

pub async fn register_device(
    State(state): State<AppState>,
    context: OrgContext,
    Json(request): Json<DeviceUpdateRequest>,
) -> Result<(StatusCode, Json<Value>), Problem> {
    let device = state
        .db
        .update_device(
            context.user_id,
            context.device_session_id,
            request.push_token.as_deref(),
            request.app_version.as_deref(),
            request.os_version.as_deref(),
        )
        .await?;
    Ok((
        StatusCode::CREATED,
        Json(json!({
            "id": device.id.to_string(),
            "platform": device.platform,
            "createdAt": device.created_at.to_rfc3339(),
        })),
    ))
}

pub async fn update_device(
    State(state): State<AppState>,
    context: OrgContext,
    Path(device_id): Path<Uuid>,
    Json(request): Json<DeviceUpdateRequest>,
) -> Result<Json<Value>, Problem> {
    if device_id != context.device_session_id {
        return Err(Problem::not_found());
    }
    let device = state
        .db
        .update_device(
            context.user_id,
            device_id,
            request.push_token.as_deref(),
            request.app_version.as_deref(),
            request.os_version.as_deref(),
        )
        .await?;
    Ok(Json(json!({
        "id": device.id.to_string(),
        "platform": device.platform,
        "createdAt": device.created_at.to_rfc3339(),
    })))
}

pub async fn revoke_device(
    State(state): State<AppState>,
    context: OrgContext,
    Path(device_id): Path<Uuid>,
) -> Result<StatusCode, Problem> {
    state
        .db
        .revoke_device(
            context.user_id,
            device_id,
            Some(context.organization_id),
            Some(context.user_id),
        )
        .await?;
    Ok(StatusCode::NO_CONTENT)
}

#[derive(Deserialize)]
pub struct InvoicesQuery {
    cursor: Option<String>,
    limit: Option<i64>,
    direction: Option<String>,
}

pub async fn list_invoices(
    State(state): State<AppState>,
    context: OrgContext,
    Query(query): Query<InvoicesQuery>,
) -> Result<Json<Value>, Problem> {
    let direction = match query.direction.as_deref() {
        Some("receivable") => Some(Direction::Receivable),
        Some("payable") => Some(Direction::Payable),
        Some(_) => {
            return Err(Problem::new(
                StatusCode::BAD_REQUEST,
                "invalidRequest",
                "direction must be receivable or payable",
            ))
        }
        None => None,
    };
    let limit = query.limit.unwrap_or(100).clamp(1, 500);
    let page = state
        .db
        .list_invoices(
            context.organization_id,
            query.cursor.as_deref(),
            limit,
            direction,
        )
        .await?;
    Ok(Json(json!({
        "invoices": page.invoices,
        "nextCursor": page.next_cursor,
    })))
}

pub async fn invoice_detail(
    State(state): State<AppState>,
    context: OrgContext,
    Path(invoice_id): Path<Uuid>,
) -> Result<Json<Value>, Problem> {
    Ok(Json(
        state
            .db
            .invoice_detail(context.organization_id, invoice_id)
            .await?,
    ))
}

fn require_capability(role: Role, capability: &'static str) -> Result<(), Problem> {
    if role.capabilities().contains(&capability) {
        Ok(())
    } else {
        Err(Problem::new(
            StatusCode::FORBIDDEN,
            "notAuthorized",
            format!("Capability {capability} required"),
        ))
    }
}

fn require_invoice_export_raw(context: &OrgContext) -> Result<(), Problem> {
    require_capability(context.role, "invoice.export_raw")
}

pub async fn invoice_source(
    State(state): State<AppState>,
    context: OrgContext,
    Path(invoice_id): Path<Uuid>,
) -> Result<Response, Problem> {
    require_invoice_export_raw(&context)?;
    let source = state
        .db
        .load_invoice_source(context.organization_id, invoice_id)
        .await?;
    state
        .db
        .audit_invoice_source_export(
            context.organization_id,
            Some(context.user_id),
            invoice_id,
            &source.sha256,
            source.byte_length,
        )
        .await?;
    let safe_number: String = source
        .invoice_number
        .chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() || c == '-' || c == '_' {
                c
            } else {
                '_'
            }
        })
        .collect();
    let filename = format!("{safe_number}.xml");
    let disposition = format!("attachment; filename=\"{filename}\"");
    let mut response = Response::builder()
        .status(StatusCode::OK)
        .header(header::CONTENT_TYPE, source.content_type.as_str())
        .header(header::CONTENT_DISPOSITION, disposition.as_str())
        .header(header::CONTENT_LENGTH, source.bytes.len())
        .body(Body::from(source.bytes))
        .map_err(|_| {
            Problem::new(
                StatusCode::INTERNAL_SERVER_ERROR,
                "internalError",
                "Failed to build source response",
            )
        })?;
    if let Ok(value) = HeaderValue::from_str(&source.sha256) {
        response.headers_mut().insert("x-content-sha256", value);
    }
    Ok(response)
}

/// Authoritative Overview projections for the active organization.
/// Clients may show cached invoice-derived totals offline as secondary only.
pub async fn dashboard(
    State(state): State<AppState>,
    context: OrgContext,
) -> Result<Json<Value>, Problem> {
    Ok(Json(
        state.db.dashboard_overview(context.organization_id).await?,
    ))
}

/// Receivables/payables aging buckets (decimal strings). Requires `dashboard.read`.
pub async fn aging_report(
    State(state): State<AppState>,
    context: OrgContext,
) -> Result<Json<Value>, Problem> {
    require_dashboard_read(&context)?;
    Ok(Json(state.db.aging_report(context.organization_id).await?))
}

/// Upcoming receivables/payables by due-date window (decimal strings). Requires `dashboard.read`.
pub async fn cash_flow_report(
    State(state): State<AppState>,
    context: OrgContext,
) -> Result<Json<Value>, Problem> {
    require_dashboard_read(&context)?;
    Ok(Json(
        state.db.cash_flow_report(context.organization_id).await?,
    ))
}

fn require_path_organization(context: &OrgContext, organization_id: Uuid) -> Result<Role, Problem> {
    context
        .memberships
        .iter()
        .find(|membership| membership.organization_id == organization_id)
        .map(|membership| membership.role)
        .ok_or_else(|| {
            Problem::new(
                StatusCode::FORBIDDEN,
                "notAuthorized",
                "Not a member of the requested organization",
            )
        })
}

/// List organization members (email + role). Any org member may read.
pub async fn list_organization_members(
    State(state): State<AppState>,
    context: OrgContext,
    Path(organization_id): Path<Uuid>,
) -> Result<Json<Value>, Problem> {
    require_path_organization(&context, organization_id)?;
    Ok(Json(
        state.db.list_organization_members(organization_id).await?,
    ))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MemberRoleUpdateRequest {
    role: String,
}

/// Change a member role. Requires `organization.manage` on the target org.
pub async fn update_organization_member_role(
    State(state): State<AppState>,
    context: OrgContext,
    Path((organization_id, user_id)): Path<(Uuid, Uuid)>,
    Json(request): Json<MemberRoleUpdateRequest>,
) -> Result<Json<Value>, Problem> {
    require_path_organization(&context, organization_id)?;
    let membership = context
        .memberships
        .iter()
        .find(|m| m.organization_id == organization_id)
        .ok_or_else(|| {
            Problem::new(
                StatusCode::FORBIDDEN,
                "notAuthorized",
                "Not a member of the requested organization",
            )
        })?;
    if !membership
        .role
        .capabilities()
        .contains(&"organization.manage")
    {
        return Err(Problem::new(
            StatusCode::FORBIDDEN,
            "notAuthorized",
            "Capability organization.manage required",
        ));
    }
    let new_role = Role::parse(&request.role)
        .ok_or_else(|| Problem::new(StatusCode::BAD_REQUEST, "invalidRequest", "Unknown role"))?;
    Ok(Json(
        state
            .db
            .update_member_role(
                organization_id,
                context.user_id,
                membership.role,
                user_id,
                new_role,
            )
            .await?,
    ))
}

fn require_ksef_connection_read(context: &OrgContext) -> Result<(), Problem> {
    if context
        .role
        .capabilities()
        .contains(&"ksef_connection.read")
    {
        Ok(())
    } else {
        Err(Problem::new(
            StatusCode::FORBIDDEN,
            "notAuthorized",
            "Capability ksef_connection.read required",
        ))
    }
}
fn require_ksef_connection_manage(context: &OrgContext) -> Result<(), Problem> {
    if context
        .role
        .capabilities()
        .contains(&"ksef_connection.manage")
    {
        Ok(())
    } else {
        Err(Problem::new(
            StatusCode::FORBIDDEN,
            "notAuthorized",
            "Capability ksef_connection.manage required",
        ))
    }
}
#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct KsefConnectionCreateRequest {
    certificate_serial: String,
    certificate_fingerprint: String,
    subject: String,
    valid_from: chrono::DateTime<chrono::Utc>,
    valid_until: chrono::DateTime<chrono::Utc>,
    provider_kind: String,
    provider_key_reference: String,
}
impl KsefConnectionCreateRequest {
    fn into_new(self) -> ksefolio_persistence::credentials::NewKsefCredential {
        ksefolio_persistence::credentials::NewKsefCredential {
            certificate_serial: self.certificate_serial,
            certificate_fingerprint: self.certificate_fingerprint,
            subject: self.subject,
            valid_from: self.valid_from,
            valid_until: self.valid_until,
            provider_kind: self.provider_kind,
            provider_key_reference: self.provider_key_reference,
        }
    }
}
pub async fn list_ksef_connections(
    State(state): State<AppState>,
    context: OrgContext,
) -> Result<Json<Value>, Problem> {
    require_ksef_connection_read(&context)?;
    Ok(Json(
        json!({"connections": state.db.list_ksef_credentials(context.organization_id).await?}),
    ))
}
pub async fn create_ksef_connection(
    State(state): State<AppState>,
    context: OrgContext,
    Json(request): Json<KsefConnectionCreateRequest>,
) -> Result<(StatusCode, Json<Value>), Problem> {
    require_ksef_connection_manage(&context)?;
    let created = state
        .db
        .create_ksef_credential(context.organization_id, request.into_new())
        .await?;
    let _ = state
        .db
        .append_audit_event(
            context.organization_id,
            Some(context.user_id),
            "ksef_connection.create",
            "ksef_credential",
            created["id"].as_str().unwrap_or(""),
            json!({"providerKind": created["providerKind"], "status": created["status"]}),
        )
        .await;
    Ok((StatusCode::CREATED, Json(created)))
}
pub async fn rotate_ksef_connection(
    State(state): State<AppState>,
    context: OrgContext,
    Path(credential_id): Path<Uuid>,
    Json(request): Json<KsefConnectionCreateRequest>,
) -> Result<Json<Value>, Problem> {
    require_ksef_connection_manage(&context)?;
    let created = state
        .db
        .rotate_ksef_credential(context.organization_id, credential_id, request.into_new())
        .await?;
    let _ = state
        .db
        .append_audit_event(
            context.organization_id,
            Some(context.user_id),
            "ksef_connection.rotate",
            "ksef_credential",
            created["id"].as_str().unwrap_or(""),
            json!({"replacedCredentialID": credential_id.to_string()}),
        )
        .await;
    Ok(Json(created))
}
pub async fn revoke_ksef_connection(
    State(state): State<AppState>,
    context: OrgContext,
    Path(credential_id): Path<Uuid>,
) -> Result<Json<Value>, Problem> {
    require_ksef_connection_manage(&context)?;
    let revoked = state
        .db
        .revoke_ksef_credential(context.organization_id, credential_id)
        .await?;
    let _ = state
        .db
        .append_audit_event(
            context.organization_id,
            Some(context.user_id),
            "ksef_connection.revoke",
            "ksef_credential",
            &credential_id.to_string(),
            json!({"status": revoked["status"]}),
        )
        .await;
    Ok(Json(revoked))
}

// ---- Bank imports -----------------------------------------------------------

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BankImportCreateRequest {
    format_hint: Option<String>,
    content_base64: String,
    profile_id: Option<String>,
    /// Inline CSV profile JSON when format is csv (profileId reserved for later).
    csv_profile_json: Option<String>,
}

pub async fn create_bank_import(
    State(state): State<AppState>,
    context: OrgContext,
    headers: axum::http::HeaderMap,
    Json(request): Json<BankImportCreateRequest>,
) -> Result<(StatusCode, Json<Value>), Problem> {
    require_capability(context.role, "bank_import.create")?;
    let idempotency_key = headers
        .get("idempotency-key")
        .and_then(|v| v.to_str().ok())
        .ok_or_else(|| {
            Problem::new(
                StatusCode::BAD_REQUEST,
                "invalidRequest",
                "Idempotency-Key header is required",
            )
        })?;
    let content = base64_decode(&request.content_base64).map_err(|_| {
        Problem::new(
            StatusCode::BAD_REQUEST,
            "invalidRequest",
            "contentBase64 is not valid base64",
        )
    })?;
    let result = state
        .db
        .create_bank_import_with_actor(
            context.organization_id,
            idempotency_key,
            request.format_hint.as_deref(),
            request.profile_id.as_deref(),
            &content,
            request.csv_profile_json.as_deref(),
            Some(context.user_id),
        )
        .await?;
    Ok((
        StatusCode::ACCEPTED,
        Json(json!({
            "id": result.id.to_string(),
            "status": result.status,
            "formatId": result.format_id,
            "sourceSha256": result.source_sha256,
            "transactionCount": result.transaction_count,
            "resourceVersion": result.resource_version.to_string(),
        })),
    ))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BankImportReverseRequest {
    reason: Option<String>,
}

/// Append-only reverse of a committed import (settlements + suggestions).
pub async fn reverse_bank_import(
    State(state): State<AppState>,
    context: OrgContext,
    Path(import_id): Path<Uuid>,
    headers: axum::http::HeaderMap,
    Json(request): Json<BankImportReverseRequest>,
) -> Result<Json<Value>, Problem> {
    require_capability(context.role, "settlement.reverse")?;
    let idempotency_key = headers
        .get("idempotency-key")
        .and_then(|v| v.to_str().ok())
        .ok_or_else(|| {
            Problem::new(
                StatusCode::BAD_REQUEST,
                "invalidRequest",
                "Idempotency-Key header is required",
            )
        })?;
    let result = state
        .db
        .reverse_bank_import(
            context.organization_id,
            import_id,
            idempotency_key,
            request.reason.as_deref(),
            Some(context.user_id),
        )
        .await?;
    Ok(Json(json!({
        "id": result.id.to_string(),
        "status": result.status,
        "formatId": result.format_id,
        "sourceSha256": result.source_sha256,
        "transactionCount": result.transaction_count,
        "resourceVersion": result.resource_version.to_string(),
    })))
}

fn base64_decode(input: &str) -> Result<Vec<u8>, ()> {
    use base64::Engine;
    base64::engine::general_purpose::STANDARD
        .decode(input.trim())
        .map_err(|_| ())
}

// ---- Bank transactions ------------------------------------------------------

#[derive(Deserialize)]
pub struct BankTransactionsQuery {
    cursor: Option<String>,
    limit: Option<i64>,
}

pub async fn list_bank_transactions(
    State(state): State<AppState>,
    context: OrgContext,
    Query(query): Query<BankTransactionsQuery>,
) -> Result<Json<Value>, Problem> {
    let limit = query.limit.unwrap_or(100).clamp(1, 500);
    let (transactions, next) = state
        .db
        .list_bank_transactions(context.organization_id, query.cursor.as_deref(), limit)
        .await?;
    Ok(Json(json!({
        "transactions": transactions,
        "nextCursor": next,
    })))
}

pub async fn bank_transaction_detail(
    State(state): State<AppState>,
    context: OrgContext,
    Path(bank_transaction_id): Path<Uuid>,
) -> Result<Json<Value>, Problem> {
    Ok(Json(
        state
            .db
            .bank_transaction_detail(context.organization_id, bank_transaction_id)
            .await?,
    ))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ClassifyBankTransactionRequest {
    reason: String,
    note: Option<String>,
    expected_resource_version: String,
}

pub async fn classify_bank_transaction(
    State(state): State<AppState>,
    context: OrgContext,
    Path(bank_transaction_id): Path<Uuid>,
    headers: axum::http::HeaderMap,
    Json(request): Json<ClassifyBankTransactionRequest>,
) -> Result<Json<Value>, Problem> {
    if !context.role.capabilities().contains(&"settlement.create") {
        return Err(Problem::new(
            StatusCode::FORBIDDEN,
            "notAuthorized",
            "Capability settlement.create required",
        ));
    }
    let idempotency_key = headers
        .get("idempotency-key")
        .and_then(|v| v.to_str().ok())
        .ok_or_else(|| {
            Problem::new(
                StatusCode::BAD_REQUEST,
                "invalidRequest",
                "Idempotency-Key header is required",
            )
        })?;
    let expected: i64 = request.expected_resource_version.parse().map_err(|_| {
        Problem::new(
            StatusCode::BAD_REQUEST,
            "invalidRequest",
            "expectedResourceVersion must be an integer string",
        )
    })?;
    let result = state
        .db
        .classify_bank_transaction(
            context.organization_id,
            bank_transaction_id,
            &request.reason,
            request.note.as_deref(),
            idempotency_key,
            expected,
            Some(context.user_id),
        )
        .await?;
    if !result.replayed {
        let _ = state
            .db
            .append_audit_event(
                context.organization_id,
                Some(context.user_id),
                ksefolio_persistence::audit::action::BANK_TRANSACTION_CLASSIFY,
                "bankTransaction",
                &result.bank_transaction_id.to_string(),
                result.to_json(),
            )
            .await;
    }
    Ok(Json(result.to_json()))
}

// ---- Reconciliation ----------------------------------------------------------

#[derive(Deserialize)]
pub struct InboxQuery {
    cursor: Option<String>,
    limit: Option<i64>,
}

/// Pending suggestions produced by the deterministic engine after bank import.
pub async fn reconciliation_inbox(
    State(state): State<AppState>,
    context: OrgContext,
    Query(query): Query<InboxQuery>,
) -> Result<Json<Value>, Problem> {
    let limit = query.limit.unwrap_or(50).clamp(1, 200);
    let (suggestions, next) = state
        .db
        .reconciliation_inbox(context.organization_id, query.cursor.as_deref(), limit)
        .await?;
    Ok(Json(json!({
        "suggestions": suggestions,
        "nextCursor": next,
    })))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ReviewRequest {
    expected_resource_version: String,
    reason: Option<String>,
    /// Optional confirm amount (partial payment). Decimal string Money shape.
    amount: Option<ReviewAmountBody>,
}

#[derive(Deserialize)]
struct ReviewAmountBody {
    amount: String,
    currency: String,
}

async fn require_review_amount_currency(
    state: &AppState,
    context: &OrgContext,
    suggestion_id: Uuid,
    requested_currency: &str,
) -> Result<(), Problem> {
    let mut tx = state.db.org_tx(context.organization_id).await?;
    let currencies = sqlx::query_as::<_, (String, String)>(
        "select bank.currency, invoice.currency
         from reconciliation_suggestions suggestion
         join bank_transactions bank
           on bank.organization_id = suggestion.organization_id
          and bank.id = suggestion.bank_transaction_id
         join invoices invoice
           on invoice.organization_id = suggestion.organization_id
          and invoice.id = suggestion.invoice_id
         where suggestion.organization_id = $1 and suggestion.id = $2",
    )
    .bind(context.organization_id)
    .bind(suggestion_id)
    .fetch_optional(&mut *tx)
    .await
    .map_err(ksefolio_persistence::PersistenceError::from)?;
    tx.commit()
        .await
        .map_err(ksefolio_persistence::PersistenceError::from)?;
    let (bank_currency, invoice_currency) = currencies.ok_or_else(Problem::not_found)?;
    if requested_currency == bank_currency && requested_currency == invoice_currency {
        Ok(())
    } else {
        Err(Problem::new(
            StatusCode::BAD_REQUEST,
            "invalidRequest",
            "amount.currency must match bank transaction and invoice currency",
        ))
    }
}

pub async fn confirm_suggestion(
    State(state): State<AppState>,
    context: OrgContext,
    Path(suggestion_id): Path<Uuid>,
    headers: axum::http::HeaderMap,
    Json(request): Json<ReviewRequest>,
) -> Result<Json<Value>, Problem> {
    review(
        &state,
        &context,
        suggestion_id,
        "confirm",
        &headers,
        &request,
    )
    .await
}

pub async fn reject_suggestion(
    State(state): State<AppState>,
    context: OrgContext,
    Path(suggestion_id): Path<Uuid>,
    headers: axum::http::HeaderMap,
    Json(request): Json<ReviewRequest>,
) -> Result<Json<Value>, Problem> {
    review(
        &state,
        &context,
        suggestion_id,
        "reject",
        &headers,
        &request,
    )
    .await
}

async fn review(
    state: &AppState,
    context: &OrgContext,
    suggestion_id: Uuid,
    action: &str,
    headers: &axum::http::HeaderMap,
    request: &ReviewRequest,
) -> Result<Json<Value>, Problem> {
    require_capability(context.role, "reconciliation.review")?;
    let idempotency_key = headers
        .get("idempotency-key")
        .and_then(|v| v.to_str().ok())
        .ok_or_else(|| {
            Problem::new(
                StatusCode::BAD_REQUEST,
                "invalidRequest",
                "Idempotency-Key header is required",
            )
        })?;
    let expected: i64 = request.expected_resource_version.parse().map_err(|_| {
        Problem::new(
            StatusCode::BAD_REQUEST,
            "invalidRequest",
            "expectedResourceVersion must be an integer string",
        )
    })?;
    let (allocate_amount, allocate_currency) = if action == "confirm" {
        match &request.amount {
            Some(body) => {
                let amount = crate::settlements::parse_persisted_money_amount(&body.amount)?;
                require_review_amount_currency(state, context, suggestion_id, &body.currency)
                    .await?;
                (Some(amount), Some(body.currency.as_str()))
            }
            None => (None, None),
        }
    } else {
        (None, None)
    };
    let result = state
        .db
        .review_suggestion(
            context.organization_id,
            suggestion_id,
            action,
            idempotency_key,
            expected,
            request.reason.as_deref(),
            allocate_amount,
            allocate_currency,
            Some(context.user_id),
        )
        .await?;
    if !result.replayed {
        ksefolio_telemetry::record_reconciliation_decision(action);
    }
    Ok(Json(json!({
        "suggestionID": result.suggestion_id.to_string(),
        "status": result.status,
        "resourceVersion": result.resource_version.to_string(),
    })))
}

// ---- Sync runs (Operations / Gate A worker) --------------------------------

fn require_dashboard_read(context: &OrgContext) -> Result<(), Problem> {
    if context.role.capabilities().contains(&"dashboard.read") {
        Ok(())
    } else {
        Err(Problem::new(
            StatusCode::FORBIDDEN,
            "notAuthorized",
            "Capability dashboard.read required",
        ))
    }
}

fn require_organization_manage(context: &OrgContext) -> Result<(), Problem> {
    if context.role.capabilities().contains(&"organization.manage") {
        Ok(())
    } else {
        Err(Problem::new(
            StatusCode::FORBIDDEN,
            "notAuthorized",
            "Capability organization.manage required",
        ))
    }
}

/// Admin ops: compare object-store keys to `raw_documents` (report-only).
pub async fn reconcile_object_store(
    State(state): State<AppState>,
    context: OrgContext,
) -> Result<Json<Value>, Problem> {
    require_organization_manage(&context)?;
    let report = state.db.reconcile_object_store().await?;
    ksefolio_telemetry::record_object_store_reconcile(report.orphans, report.missing);
    Ok(Json(json!({
        "orphans": report.orphans,
        "missing": report.missing,
        "storeObjects": report.store_objects,
        "referencedObjects": report.referenced_objects,
    })))
}

#[derive(Deserialize)]
pub struct SyncRunsQuery {
    cursor: Option<String>,
    limit: Option<i64>,
}

pub async fn list_sync_runs(
    State(state): State<AppState>,
    context: OrgContext,
    Query(query): Query<SyncRunsQuery>,
) -> Result<Json<Value>, Problem> {
    require_dashboard_read(&context)?;
    let limit = query.limit.unwrap_or(50).clamp(1, 200);
    let (runs, next_cursor) = state
        .db
        .list_sync_runs(context.organization_id, query.cursor.as_deref(), limit)
        .await?;
    Ok(Json(json!({
        "runs": runs,
        "nextCursor": next_cursor,
    })))
}

pub async fn get_sync_run(
    State(state): State<AppState>,
    context: OrgContext,
    Path(sync_run_id): Path<Uuid>,
) -> Result<Json<Value>, Problem> {
    require_dashboard_read(&context)?;
    Ok(Json(
        state
            .db
            .get_sync_run(context.organization_id, sync_run_id)
            .await?,
    ))
}

pub async fn enqueue_sync_run(
    State(state): State<AppState>,
    context: OrgContext,
    headers: axum::http::HeaderMap,
) -> Result<(StatusCode, Json<Value>), Problem> {
    require_organization_manage(&context)?;
    let idempotency_key = headers
        .get("idempotency-key")
        .and_then(|v| v.to_str().ok())
        .ok_or_else(|| {
            Problem::new(
                StatusCode::BAD_REQUEST,
                "invalidRequest",
                "Idempotency-Key header is required",
            )
        })?;
    let (status, body) = state
        .db
        .enqueue_sync_run(
            context.organization_id,
            idempotency_key,
            Some(context.user_id),
        )
        .await?;
    let code = StatusCode::from_u16(status).unwrap_or(StatusCode::ACCEPTED);
    Ok((code, Json(body)))
}

// ---- Dead-letter jobs (accountant+) ----------------------------------------

fn require_dead_letters(context: &OrgContext) -> Result<(), Problem> {
    if context.role.capabilities().contains(&"jobs.dead_letters") {
        Ok(())
    } else {
        Err(Problem::new(
            StatusCode::FORBIDDEN,
            "notAuthorized",
            "Capability jobs.dead_letters required",
        ))
    }
}

#[derive(Deserialize)]
pub struct DeadLettersQuery {
    cursor: Option<String>,
    limit: Option<i64>,
}

pub async fn list_dead_letters(
    State(state): State<AppState>,
    context: OrgContext,
    Query(query): Query<DeadLettersQuery>,
) -> Result<Json<Value>, Problem> {
    require_dead_letters(&context)?;
    let limit = query.limit.unwrap_or(50).clamp(1, 200);
    let (jobs, next_cursor) = state
        .db
        .list_dead_letter_jobs(context.organization_id, query.cursor.as_deref(), limit)
        .await?;
    Ok(Json(json!({
        "jobs": jobs,
        "nextCursor": next_cursor,
    })))
}

pub async fn requeue_job(
    State(state): State<AppState>,
    context: OrgContext,
    Path(job_id): Path<Uuid>,
    headers: axum::http::HeaderMap,
) -> Result<Json<Value>, Problem> {
    require_dead_letters(&context)?;
    let idempotency_key = headers
        .get("idempotency-key")
        .and_then(|v| v.to_str().ok())
        .ok_or_else(|| {
            Problem::new(
                StatusCode::BAD_REQUEST,
                "invalidRequest",
                "Idempotency-Key header is required",
            )
        })?;
    Ok(Json(
        state
            .db
            .requeue_dead_letter_job(
                context.organization_id,
                job_id,
                idempotency_key,
                Some(context.user_id),
            )
            .await?,
    ))
}

// ---- Audit events (append-only reads) --------------------------------------

fn require_audit_read(context: &OrgContext) -> Result<(), Problem> {
    if context.role.capabilities().contains(&"audit.read") {
        Ok(())
    } else {
        Err(Problem::new(
            StatusCode::FORBIDDEN,
            "notAuthorized",
            "Capability audit.read required",
        ))
    }
}

#[derive(Deserialize)]
pub struct AuditEventsQuery {
    cursor: Option<String>,
    limit: Option<i64>,
}

pub async fn list_audit_events(
    State(state): State<AppState>,
    context: OrgContext,
    Query(query): Query<AuditEventsQuery>,
) -> Result<Json<Value>, Problem> {
    require_audit_read(&context)?;
    let limit = query.limit.unwrap_or(50).clamp(1, 200);
    let (events, next_cursor) = state
        .db
        .list_audit_events(context.organization_id, query.cursor.as_deref(), limit)
        .await?;
    Ok(Json(json!({
        "events": events,
        "nextCursor": next_cursor,
    })))
}

pub async fn get_notification_event(
    State(state): State<AppState>,
    context: OrgContext,
    Path(event_id): Path<Uuid>,
) -> Result<Json<Value>, Problem> {
    Ok(Json(
        state
            .db
            .notification_event(context.organization_id, event_id)
            .await?,
    ))
}

// ---- Privacy: org export + user deletion (§21.2) ----------------------------

fn require_invoice_read(role: Role) -> Result<(), Problem> {
    require_capability(role, "invoice.read")
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct OrgExportRequest {
    #[serde(default = "default_export_format")]
    format: String,
    #[serde(default)]
    include_raw: bool,
}

fn default_export_format() -> String {
    "json".into()
}

pub async fn create_org_export(
    State(state): State<AppState>,
    context: OrgContext,
    Path(organization_id): Path<Uuid>,
    headers: axum::http::HeaderMap,
    Json(request): Json<OrgExportRequest>,
) -> Result<(StatusCode, Json<Value>), Problem> {
    let role = require_path_organization(&context, organization_id)?;
    require_invoice_read(role)?;
    if request.include_raw {
        require_capability(role, "invoice.export_raw")?;
    }
    let idempotency_key = headers
        .get("idempotency-key")
        .and_then(|v| v.to_str().ok())
        .ok_or_else(|| {
            Problem::new(
                StatusCode::BAD_REQUEST,
                "invalidRequest",
                "Idempotency-Key header is required",
            )
        })?;
    let (status, body) = state
        .db
        .enqueue_org_export(
            organization_id,
            context.user_id,
            idempotency_key,
            &request.format,
            request.include_raw,
        )
        .await?;
    let code = StatusCode::from_u16(status).unwrap_or(StatusCode::ACCEPTED);
    Ok((code, Json(body)))
}

pub async fn get_org_export(
    State(state): State<AppState>,
    context: OrgContext,
    Path((organization_id, export_id)): Path<(Uuid, Uuid)>,
) -> Result<Json<Value>, Problem> {
    let role = require_path_organization(&context, organization_id)?;
    require_invoice_read(role)?;
    Ok(Json(
        state
            .db
            .get_org_export_for_client(organization_id, export_id, context.user_id)
            .await?,
    ))
}

/// Convenience poll: latest export requested by the authenticated user in the
/// active organization (`X-KSeF-Organization` / first membership).
pub async fn get_me_export(
    State(state): State<AppState>,
    context: OrgContext,
) -> Result<Json<Value>, Problem> {
    require_invoice_read(context.role)?;
    Ok(Json(
        state
            .db
            .latest_user_org_export_for_client(context.organization_id, context.user_id)
            .await?,
    ))
}

pub async fn download_export(
    State(state): State<AppState>,
    context: UserContext,
    Path(download_token): Path<String>,
) -> Result<Response, Problem> {
    let (content_type, filename, bytes) = state
        .db
        .load_export_download(&download_token, context.user_id)
        .await?;
    let disposition = format!("attachment; filename=\"{filename}\"");
    let mut response = Response::builder()
        .status(StatusCode::OK)
        .header(header::CONTENT_TYPE, content_type.as_str())
        .header(header::CONTENT_DISPOSITION, disposition.as_str())
        .header(header::CONTENT_LENGTH, bytes.len())
        .body(Body::from(bytes))
        .map_err(|_| {
            Problem::new(
                StatusCode::INTERNAL_SERVER_ERROR,
                "internalError",
                "Failed to build export response",
            )
        })?;
    response.headers_mut().insert(
        header::CACHE_CONTROL,
        HeaderValue::from_static("private, no-store"),
    );
    Ok(response)
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DeletionRequestBody {
    /// Optional client acknowledgement that legal hold was shown.
    #[serde(default)]
    acknowledge_legal_hold: bool,
}

pub async fn create_deletion_request(
    State(state): State<AppState>,
    context: UserContext,
    Json(request): Json<DeletionRequestBody>,
) -> Result<(StatusCode, Json<Value>), Problem> {
    if !request.acknowledge_legal_hold {
        return Err(Problem::new(
            StatusCode::BAD_REQUEST,
            "invalidRequest",
            "acknowledgeLegalHold must be true",
        ));
    }
    let body = state.db.create_deletion_request(context.user_id).await?;
    Ok((StatusCode::ACCEPTED, Json(body)))
}

// ---- Health ------------------------------------------------------------------

pub async fn health_live() -> impl IntoResponse {
    Json(json!({ "status": "live" }))
}

pub async fn health_ready(State(state): State<AppState>) -> impl IntoResponse {
    let report = crate::doctor::collect_report(&state.db, &state.identity, &state.oidc).await;
    let status = if report.is_ready() {
        StatusCode::OK
    } else {
        StatusCode::SERVICE_UNAVAILABLE
    };
    (status, Json(report.to_json()))
}

#[cfg(test)]
mod sse_shutdown_tests {
    use super::end_stream_on_shutdown;
    use axum::body::to_bytes;
    use axum::response::sse::{Event, KeepAlive, Sse};
    use axum::response::IntoResponse;
    use std::convert::Infallible;
    use std::time::Duration;

    #[tokio::test]
    async fn active_event_stream_reaches_eof_when_shutdown_is_signaled() {
        let (trigger, token) = crate::shutdown_channel();
        let stream = end_stream_on_shutdown(
            futures::stream::pending::<Result<Event, Infallible>>(),
            token,
        );
        let response = Sse::new(stream)
            .keep_alive(KeepAlive::default())
            .into_response();

        trigger.shutdown();

        let bytes = tokio::time::timeout(
            Duration::from_millis(100),
            to_bytes(response.into_body(), 1024),
        )
        .await
        .expect("shutdown must close the SSE response body promptly")
        .expect("read closed SSE body");
        assert!(bytes.is_empty(), "shutdown SSE body must end with EOF");
    }
}
