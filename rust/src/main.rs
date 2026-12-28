use std::{
    collections::HashMap,
    net::SocketAddr,
    sync::{
        atomic::{AtomicUsize, Ordering},
        Arc,
    },
    time::{SystemTime, UNIX_EPOCH},
};

use argon2::{
    password_hash::{rand_core::OsRng, PasswordHash, PasswordHasher, PasswordVerifier, SaltString},
    Argon2,
};
use axum::{
    async_trait,
    extract::{FromRequestParts, Path, Query, State},
    http::{header, request::Parts, StatusCode},
    response::{
        sse::{Event, Sse},
        IntoResponse, Response,
    },
    routing::{delete, get, post},
    Json, Router,
};
use futures_util::TryStreamExt;
use jsonwebtoken::{decode, encode, DecodingKey, EncodingKey, Header, Validation};
use mongodb::{
    bson::{doc, oid::ObjectId, DateTime as BsonDateTime, Document},
    options::IndexOptions,
    Client, Collection, Database, IndexModel,
};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use tower_http::cors::CorsLayer;

#[derive(Clone)]
struct AppState {
    db: Option<Database>,
    jwt_secret: String,
    groq_keys: Vec<String>,
    groq_index: Arc<AtomicUsize>,
    nvidia_keys: Vec<String>,
    nvidia_index: Arc<AtomicUsize>,
    gemini_keys: Vec<String>,
    gemini_index: Arc<AtomicUsize>,
    openrouter_keys: Vec<String>,
    openrouter_index: Arc<AtomicUsize>,
    http: reqwest::Client,
}

struct ProviderSpec {
    id: &'static str,
    chat_url: &'static str,
    models_url: &'static str,
    env_name: &'static str,
    keys: Vec<String>,
    index: Arc<AtomicUsize>,
    stream: bool,
}

fn provider_spec(state: &AppState, provider: &str) -> ProviderSpec {
    match provider.trim().to_lowercase().as_str() {
        "nvidia" => ProviderSpec {
            id: "nvidia",
            chat_url: "https://integrate.api.nvidia.com/v1/chat/completions",
            models_url: "https://integrate.api.nvidia.com/v1/models",
            env_name: "NVIDIA_API_KEYS",
            keys: state.nvidia_keys.clone(),
            index: Arc::clone(&state.nvidia_index),
            stream: true,
        },
        "gemini" => ProviderSpec {
            id: "gemini",
            chat_url: "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions",
            models_url: "https://generativelanguage.googleapis.com/v1beta/openai/models",
            env_name: "GEMINI_API_KEYS",
            keys: state.gemini_keys.clone(),
            index: Arc::clone(&state.gemini_index),
            stream: true,
        },
        "openrouter" => ProviderSpec {
            id: "openrouter",
            chat_url: "https://openrouter.ai/api/v1/chat/completions",
            models_url: "https://openrouter.ai/api/v1/models",
            env_name: "OPENROUTER_API_KEYS",
            keys: state.openrouter_keys.clone(),
            index: Arc::clone(&state.openrouter_index),
            stream: true,
        },
        _ => ProviderSpec {
            id: "groq",
            chat_url: "https://api.groq.com/openai/v1/chat/completions",
            models_url: "https://api.groq.com/openai/v1/models",
            env_name: "GROQ_API_KEYS",
            keys: state.groq_keys.clone(),
            index: Arc::clone(&state.groq_index),
            stream: true,
        },
    }
}

fn build_provider_post(
    state: &AppState,
    spec: &ProviderSpec,
    key: &str,
    body: &Value,
) -> reqwest::RequestBuilder {
    let req = state.http.post(spec.chat_url).bearer_auth(key).json(body);
    if spec.id == "openrouter" {
        req.header(
            "HTTP-Referer",
            "https://milos-mustapha-laadnanis-projects.vercel.app",
        )
        .header("X-Title", "MILOS")
    } else {
        req
    }
}

fn parse_keys_env(primary: &str, fallback: &str) -> Vec<String> {
    let raw = std::env::var(primary)
        .ok()
        .filter(|s| !s.trim().is_empty())
        .or_else(|| std::env::var(fallback).ok())
        .unwrap_or_default();
    raw.split(',')
        .map(|s| {
            s.trim()
                .trim_matches(|c| c == '"' || c == '\'')
                .trim()
                .to_string()
        })
        .filter(|s| !s.is_empty())
        .collect()
}

fn require_db(state: &AppState) -> Result<&Database, ApiError> {
    state.db.as_ref().ok_or_else(|| {
        ApiError(
            StatusCode::SERVICE_UNAVAILABLE,
            "Database not configured (MONGODB_URI missing)".into(),
        )
    })
}

#[derive(Debug, Serialize, Deserialize)]
struct Claims {
    sub: String,
    email: String,
    exp: usize,
}

#[derive(Debug, Serialize, Deserialize)]
struct UserDoc {
    #[serde(rename = "_id")]
    id: ObjectId,
    email: String,
    password_hash: String,
    created_at: BsonDateTime,
}

#[derive(Debug, Serialize, Deserialize, Default)]
struct BackupDoc {
    #[serde(rename = "_id")]
    user_id: String,
    #[serde(default)]
    tasks: Vec<Value>,
    #[serde(default)]
    progress: Value,
    #[serde(default)]
    deleted_tasks: HashMap<String, String>,
    updated_at: Option<BsonDateTime>,
}

fn default_true() -> bool {
    true
}

fn default_provider() -> String {
    "groq".into()
}

fn default_system_prompt() -> String {
    SYSTEM_PROMPT_TEMPLATE.into()
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct AiModelEntry {
    id: String,
    name: String,
    #[serde(default = "default_provider")]
    provider: String,
    #[serde(default = "default_true")]
    enabled: bool,
    #[serde(default)]
    icon: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct AiConfigDoc {
    #[serde(rename = "_id")]
    id: String,
    version: String,
    default_model: String,
    models: Vec<AiModelEntry>,
    updated_at: Option<BsonDateTime>,
    #[serde(default)]
    thinking_model_id: Option<String>,
    #[serde(default = "default_system_prompt")]
    system_prompt: String,
}

#[derive(Debug, Serialize, Deserialize)]
struct UsageLogDoc {
    user_email: String,
    model: String,
    #[serde(default = "default_provider")]
    provider: String,
    prompt_tokens: u64,
    completion_tokens: u64,
    total_tokens: u64,
    created_at: BsonDateTime,
}

fn default_ai_config() -> AiConfigDoc {
    AiConfigDoc {
        id: "models".into(),
        version: "v1-default".into(),
        default_model: "openai/gpt-oss-20b".into(),
        models: vec![
            AiModelEntry {
                id: "openai/gpt-oss-20b".into(),
                name: "GPT-OSS 20B (fast)".into(),
                provider: "groq".into(),
                enabled: true,
                icon: String::new(),
            },
            AiModelEntry {
                id: "openai/gpt-oss-120b".into(),
                name: "GPT-OSS 120B".into(),
                provider: "groq".into(),
                enabled: true,
                icon: String::new(),
            },
            AiModelEntry {
                id: "qwen/qwen3.8-27b".into(),
                name: "Qwen 3.8 27B".into(),
                provider: "groq".into(),
                enabled: true,
                icon: String::new(),
            },
            AiModelEntry {
                id: "allam-2-7b".into(),
                name: "ALLaM 2 7B (Arabic)".into(),
                provider: "groq".into(),
                enabled: true,
                icon: String::new(),
            },
        ],
        updated_at: None,
        thinking_model_id: None,
        system_prompt: default_system_prompt(),
    }
}

fn require_admin(state: &AppState, headers: &axum::http::HeaderMap) -> Result<(), ApiError> {
    let expected = std::env::var("ADMIN_SECRET").unwrap_or_else(|_| state.jwt_secret.clone());
    let provided = headers
        .get("x-admin-secret")
        .and_then(|v| v.to_str().ok())
        .unwrap_or("");
    if provided.is_empty() || provided != expected {
        return Err(ApiError(
            StatusCode::UNAUTHORIZED,
            "Invalid admin secret".into(),
        ));
    }
    Ok(())
}

#[derive(Debug)]
struct ApiError(StatusCode, String);

fn github_models_retired() -> ApiError {
    ApiError(
        StatusCode::GONE,
        "GitHub Models was retired on July 30, 2026. This token and endpoint can no longer be used for model inference.".into(),
    )
}

impl IntoResponse for ApiError {
    fn into_response(self) -> Response {
        (self.0, Json(json!({ "error": self.1 }))).into_response()
    }
}

struct AuthUser {
    user_id: String,
    email: String,
}

#[async_trait]
impl FromRequestParts<AppState> for AuthUser {
    type Rejection = ApiError;

    async fn from_request_parts(
        parts: &mut Parts,
        state: &AppState,
    ) -> Result<Self, Self::Rejection> {
        let auth_header = parts
            .headers
            .get(header::AUTHORIZATION)
            .and_then(|v| v.to_str().ok())
            .ok_or_else(|| {
                ApiError(
                    StatusCode::UNAUTHORIZED,
                    "Missing Authorization header".into(),
                )
            })?;

        let token = auth_header
            .strip_prefix("Bearer ")
            .ok_or_else(|| ApiError(StatusCode::UNAUTHORIZED, "Invalid Bearer token".into()))?;

        let decoded = decode::<Claims>(
            token,
            &DecodingKey::from_secret(state.jwt_secret.as_bytes()),
            &Validation::default(),
        )
        .map_err(|_| ApiError(StatusCode::UNAUTHORIZED, "Invalid or expired token".into()))?;

        Ok(AuthUser {
            user_id: decoded.claims.sub,
            email: decoded.claims.email,
        })
    }
}

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    dotenvy::dotenv().ok();

    let mongo_uri = std::env::var("MONGODB_URI").unwrap_or_default();
    let db_name = std::env::var("MONGODB_DB").unwrap_or_else(|_| "milos".into());
    let jwt_secret = std::env::var("JWT_SECRET")
        .unwrap_or_else(|_| "change-this-jwt-secret-in-production".into());
    let port: u16 = std::env::var("PORT")
        .ok()
        .and_then(|p| p.parse().ok())
        .unwrap_or(8080);

    if mongo_uri.is_empty() {
        eprintln!("⚠️  WARNING: MONGODB_URI is not set — DB endpoints will return 503");
    }

    let groq_keys = parse_keys_env("GROQ_API_KEYS", "GROQ_API_KEY");
    let nvidia_keys = parse_keys_env("NVIDIA_API_KEYS", "NVIDIA_API_KEY");
    let gemini_keys = parse_keys_env("GEMINI_API_KEYS", "GEMINI_API_KEY");
    let openrouter_keys = parse_keys_env("OPENROUTER_API_KEYS", "OPENROUTER_API_KEY");
    let db = if mongo_uri.is_empty() {
        None
    } else {
        let client = Client::with_uri_str(&mongo_uri).await?;
        let db = client.database(&db_name);

        // Ensure unique email index on users collection.
        let users: Collection<UserDoc> = db.collection("users");
        let email_index = IndexModel::builder()
            .keys(doc! { "email": 1 })
            .options(IndexOptions::builder().unique(true).build())
            .build();
        users.create_index(email_index).await?;

        let reports: Collection<Document> = db.collection("daily_reports");
        let report_index = IndexModel::builder()
            .keys(doc! { "user_id": 1, "report_date": 1 })
            .options(IndexOptions::builder().unique(true).build())
            .build();
        reports.create_index(report_index).await?;

        // Optional startup seed configured only through environment variables.
        if let (Ok(email), Ok(password)) = (
            std::env::var("ADMIN_EMAIL"),
            std::env::var("ADMIN_PASSWORD"),
        ) {
            let clean_email = email.trim().to_lowercase();
            if !clean_email.is_empty() && !password.is_empty() {
                seed_user(&users, &clean_email, &password).await?;
            }
        }
        Some(db)
    };

    let state = AppState {
        db,
        jwt_secret,
        groq_keys,
        groq_index: Arc::new(AtomicUsize::new(0)),
        nvidia_keys,
        nvidia_index: Arc::new(AtomicUsize::new(0)),
        gemini_keys,
        gemini_index: Arc::new(AtomicUsize::new(0)),
        openrouter_keys,
        openrouter_index: Arc::new(AtomicUsize::new(0)),
        http: reqwest::Client::builder()
            .connect_timeout(std::time::Duration::from_secs(12))
            .timeout(std::time::Duration::from_secs(55))
            .pool_max_idle_per_host(0)
            .http1_only()
            .build()?,
    };

    let app = Router::new()
        .route("/", get(health))
        .route("/health", get(health))
        .route("/api/auth/login", post(login))
        .route("/api/auth/me", get(me))
        .route("/api/admin/users", get(list_users).post(create_user))
        .route("/api/admin/users/:id", delete(delete_user))
        .route("/api/admin/db", get(admin_db))
        .route("/api/admin/usage", get(admin_usage))
        .route(
            "/api/admin/models",
            get(admin_get_models).put(admin_save_models),
        )
        .route("/api/admin/groq-models", get(admin_groq_models))
        .route("/api/admin/nvidia-models", get(admin_nvidia_models))
        .route("/api/admin/gemini-models", get(admin_gemini_models))
        .route("/api/admin/openrouter-models", get(admin_openrouter_models))
        .route("/api/admin/github-models", get(admin_github_models))
        .route(
            "/api/admin/provider-models/:provider",
            get(admin_provider_models),
        )
        .route("/api/admin/test-model", post(admin_test_model))
        .route("/api/backup/sync", post(sync_backup))
        .route("/api/backup/restore", get(restore_backup))
        .route("/api/backup/clear", delete(clear_backup))
        .route("/api/cron/daily-reports", post(cron_daily_reports))
        .route("/api/reports/daily", get(list_daily_reports))
        .route("/api/ai/models", get(get_ai_models))
        .route("/api/ai/chat", post(ai_chat))
        .route("/api/ai/chat/stream", post(ai_chat_stream))
        .route("/api/mcp", post(mcp_endpoint).get(mcp_probe))
        .route("/api/auth/pats", post(create_pat).get(list_pats))
        .route("/api/auth/pats/:id", delete(delete_pat))
        .layer(CorsLayer::permissive())
        .with_state(state);

    let addr = SocketAddr::from(([0, 0, 0, 0], port));
    println!("MILOS Rust server listening on http://{addr}");
    let listener = tokio::net::TcpListener::bind(addr).await?;
    axum::serve(listener, app).await?;
    Ok(())
}

async fn seed_user(
    users: &Collection<UserDoc>,
    email: &str,
    password: &str,
) -> Result<(), Box<dyn std::error::Error>> {
    if users.find_one(doc! { "email": email }).await?.is_some() {
        return Ok(());
    }
    let salt = SaltString::generate(&mut OsRng);
    let password_hash = Argon2::default()
        .hash_password(password.as_bytes(), &salt)
        .map_err(|e| format!("Failed to hash password: {e}"))?
        .to_string();

    users
        .insert_one(UserDoc {
            id: ObjectId::new(),
            email: email.to_string(),
            password_hash,
            created_at: BsonDateTime::now(),
        })
        .await?;
    println!("Seeded user account for {email}");
    Ok(())
}

async fn health() -> Json<Value> {
    Json(json!({ "status": "ok" }))
}

#[derive(Deserialize)]
struct LoginRequest {
    email: String,
    password: String,
}

async fn login(
    State(state): State<AppState>,
    Json(payload): Json<LoginRequest>,
) -> Result<Json<Value>, ApiError> {
    let email = payload.email.trim().to_lowercase();
    if email.is_empty() || payload.password.is_empty() {
        return Err(ApiError(
            StatusCode::BAD_REQUEST,
            "Email and password are required".into(),
        ));
    }

    let users: Collection<UserDoc> = require_db(&state)?.collection("users");
    let user = users
        .find_one(doc! { "email": &email })
        .await
        .map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?
        .ok_or_else(|| ApiError(StatusCode::UNAUTHORIZED, "Invalid email or password".into()))?;

    let parsed_hash = PasswordHash::new(&user.password_hash).map_err(|_| {
        ApiError(
            StatusCode::INTERNAL_SERVER_ERROR,
            "Corrupt password hash".into(),
        )
    })?;

    Argon2::default()
        .verify_password(payload.password.as_bytes(), &parsed_hash)
        .map_err(|_| ApiError(StatusCode::UNAUTHORIZED, "Invalid email or password".into()))?;

    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs() as usize;
    let claims = Claims {
        sub: user.id.to_hex(),
        email: user.email.clone(),
        exp: now + 60 * 60 * 24 * 30, // 30 days
    };

    let token = encode(
        &Header::default(),
        &claims,
        &EncodingKey::from_secret(state.jwt_secret.as_bytes()),
    )
    .map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;

    Ok(Json(json!({
        "token": token,
        "email": user.email,
    })))
}

async fn me(auth: AuthUser) -> Json<Value> {
    Json(json!({ "email": auth.email }))
}

async fn create_user(
    State(state): State<AppState>,
    headers: axum::http::HeaderMap,
    Json(payload): Json<LoginRequest>,
) -> Result<Json<Value>, ApiError> {
    require_admin(&state, &headers)?;

    let email = payload.email.trim().to_lowercase();
    if email.is_empty() || payload.password.is_empty() {
        return Err(ApiError(
            StatusCode::BAD_REQUEST,
            "Email and password are required".into(),
        ));
    }

    let users: Collection<UserDoc> = require_db(&state)?.collection("users");
    if users
        .find_one(doc! { "email": &email })
        .await
        .map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?
        .is_some()
    {
        return Err(ApiError(StatusCode::CONFLICT, "User already exists".into()));
    }

    let salt = SaltString::generate(&mut OsRng);
    let password_hash = Argon2::default()
        .hash_password(payload.password.as_bytes(), &salt)
        .map_err(|e| {
            ApiError(
                StatusCode::INTERNAL_SERVER_ERROR,
                format!("Hash error: {e}"),
            )
        })?
        .to_string();

    users
        .insert_one(UserDoc {
            id: ObjectId::new(),
            email: email.clone(),
            password_hash,
            created_at: BsonDateTime::now(),
        })
        .await
        .map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;

    Ok(Json(json!({ "created": true, "email": email })))
}

async fn list_users(
    State(state): State<AppState>,
    headers: axum::http::HeaderMap,
) -> Result<Json<Value>, ApiError> {
    require_admin(&state, &headers)?;
    let users: Collection<UserDoc> = require_db(&state)?.collection("users");
    let mut cursor = users
        .find(doc! {})
        .await
        .map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;

    let mut list = Vec::new();
    while cursor
        .advance()
        .await
        .map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?
    {
        let u = cursor
            .deserialize_current()
            .map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
        list.push(json!({
            "id": u.id.to_hex(),
            "email": u.email,
            "created_at_ms": u.created_at.timestamp_millis(),
        }));
    }
    Ok(Json(json!({ "users": list })))
}

async fn delete_user(
    State(state): State<AppState>,
    headers: axum::http::HeaderMap,
    Path(id): Path<String>,
) -> Result<Json<Value>, ApiError> {
    require_admin(&state, &headers)?;
    let oid = ObjectId::parse_str(&id)
        .map_err(|_| ApiError(StatusCode::BAD_REQUEST, "Invalid user id".into()))?;
    let users: Collection<UserDoc> = require_db(&state)?.collection("users");
    let res = users
        .delete_one(doc! { "_id": oid })
        .await
        .map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
    Ok(Json(json!({ "deleted": res.deleted_count > 0 })))
}

async fn admin_db(
    State(state): State<AppState>,
    headers: axum::http::HeaderMap,
) -> Result<Json<Value>, ApiError> {
    require_admin(&state, &headers)?;
    let db = require_db(&state)?;
    let names = db
        .list_collection_names()
        .await
        .map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;

    let mut collections = serde_json::Map::new();
    for name in names {
        let coll: Collection<Document> = db.collection(&name);
        let mut cursor = coll
            .find(doc! {})
            .await
            .map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
        let mut docs = Vec::new();
        while cursor
            .advance()
            .await
            .map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?
        {
            let mut d = cursor
                .deserialize_current()
                .map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
            if name == "users" && d.contains_key("password_hash") {
                d.insert("password_hash", "[redacted]");
            }
            let val = serde_json::to_value(&d).unwrap_or(Value::Null);
            docs.push(val);
        }
        collections.insert(name, Value::Array(docs));
    }
    Ok(Json(json!({ "collections": collections })))
}

async fn admin_usage(
    State(state): State<AppState>,
    headers: axum::http::HeaderMap,
) -> Result<Json<Value>, ApiError> {
    require_admin(&state, &headers)?;
    let db = require_db(&state)?;

    let users_count = db
        .collection::<Document>("users")
        .count_documents(doc! {})
        .await
        .unwrap_or(0);
    let backups_count = db
        .collection::<Document>("user_backups")
        .count_documents(doc! {})
        .await
        .unwrap_or(0);

    let logs_coll: Collection<UsageLogDoc> = db.collection("usage_logs");
    let mut cursor = logs_coll
        .find(doc! {})
        .await
        .map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;

    let mut total_requests: u64 = 0;
    let mut total_tokens: u64 = 0;
    let mut prompt_tokens: u64 = 0;
    let mut completion_tokens: u64 = 0;
    let mut by_model: HashMap<String, (u64, u64)> = HashMap::new();
    let mut by_user: HashMap<String, (u64, u64)> = HashMap::new();
    let mut all_logs = Vec::new();

    while cursor
        .advance()
        .await
        .map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?
    {
        if let Ok(log) = cursor.deserialize_current() {
            total_requests += 1;
            total_tokens += log.total_tokens;
            prompt_tokens += log.prompt_tokens;
            completion_tokens += log.completion_tokens;

            let m = by_model.entry(log.model.clone()).or_insert((0, 0));
            m.0 += 1;
            m.1 += log.total_tokens;

            let u = by_user.entry(log.user_email.clone()).or_insert((0, 0));
            u.0 += 1;
            u.1 += log.total_tokens;

            all_logs.push(json!({
                "user_email": log.user_email,
                "model": log.model,
                "provider": log.provider,
                "prompt_tokens": log.prompt_tokens,
                "completion_tokens": log.completion_tokens,
                "total_tokens": log.total_tokens,
                "created_at_ms": log.created_at.timestamp_millis(),
            }));
        }
    }

    all_logs.reverse();
    all_logs.truncate(50);

    let model_stats: Vec<Value> = by_model
        .into_iter()
        .map(|(model, (requests, tokens))| {
            json!({ "model": model, "requests": requests, "tokens": tokens })
        })
        .collect();
    let user_stats: Vec<Value> = by_user
        .into_iter()
        .map(|(email, (requests, tokens))| {
            json!({ "email": email, "requests": requests, "tokens": tokens })
        })
        .collect();

    Ok(Json(json!({
        "total_users": users_count,
        "total_backups": backups_count,
        "total_requests": total_requests,
        "total_tokens": total_tokens,
        "prompt_tokens": prompt_tokens,
        "completion_tokens": completion_tokens,
        "by_model": model_stats,
        "by_user": user_stats,
        "recent": all_logs,
    })))
}

async fn load_ai_config(state: &AppState) -> AiConfigDoc {
    if let Some(db) = &state.db {
        let coll: Collection<AiConfigDoc> = db.collection("ai_config");
        if let Ok(Some(cfg)) = coll.find_one(doc! { "_id": "models" }).await {
            return cfg;
        }
    }
    default_ai_config()
}

async fn admin_get_models(
    State(state): State<AppState>,
    headers: axum::http::HeaderMap,
) -> Result<Json<Value>, ApiError> {
    require_admin(&state, &headers)?;
    let cfg = load_ai_config(&state).await;
    Ok(Json(json!({
        "version": cfg.version,
        "default_model": cfg.default_model,
        "thinking_model_id": cfg.thinking_model_id,
        "system_prompt": cfg.system_prompt,
        "models": cfg.models,
    })))
}

#[derive(Deserialize)]
struct SaveModelsRequest {
    default_model: String,
    models: Vec<AiModelEntry>,
    #[serde(default)]
    thinking_model_id: Option<String>,
    #[serde(default)]
    system_prompt: Option<String>,
}

async fn admin_save_models(
    State(state): State<AppState>,
    headers: axum::http::HeaderMap,
    Json(payload): Json<SaveModelsRequest>,
) -> Result<Json<Value>, ApiError> {
    require_admin(&state, &headers)?;
    let db = require_db(&state)?;

    if payload.models.is_empty() {
        return Err(ApiError(
            StatusCode::BAD_REQUEST,
            "At least one model is required".into(),
        ));
    }
    if payload
        .system_prompt
        .as_deref()
        .is_some_and(|prompt| prompt.trim().is_empty())
    {
        return Err(ApiError(
            StatusCode::BAD_REQUEST,
            "System prompt cannot be empty".into(),
        ));
    }
    if payload
        .system_prompt
        .as_ref()
        .is_some_and(|prompt| prompt.len() > 30_000)
    {
        return Err(ApiError(
            StatusCode::BAD_REQUEST,
            "System prompt must be 30,000 bytes or less".into(),
        ));
    }

    let thinking_model_id = payload
        .thinking_model_id
        .filter(|model_id| !model_id.trim().is_empty());
    if thinking_model_id.as_ref().is_some_and(|model_id| {
        !payload
            .models
            .iter()
            .any(|model| model.id == *model_id && model.enabled)
    }) {
        return Err(ApiError(
            StatusCode::BAD_REQUEST,
            "Thinking model must be enabled in the model list".into(),
        ));
    }

    let version = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis()
        .to_string();

    let system_prompt = match payload.system_prompt {
        Some(prompt) => prompt,
        None => load_ai_config(&state).await.system_prompt,
    };
    let cfg = AiConfigDoc {
        id: "models".into(),
        version: version.clone(),
        default_model: payload.default_model,
        models: payload.models,
        updated_at: Some(BsonDateTime::now()),
        thinking_model_id,
        system_prompt,
    };

    let coll: Collection<AiConfigDoc> = db.collection("ai_config");
    let bson_models = mongodb::bson::to_bson(&cfg.models)
        .map_err(|e| ApiError(StatusCode::BAD_REQUEST, e.to_string()))?;

    coll.update_one(
        doc! { "_id": "models" },
        doc! {
            "$set": {
                "version": &cfg.version,
                "default_model": &cfg.default_model,
                "thinking_model_id": &cfg.thinking_model_id,
                "system_prompt": &cfg.system_prompt,
                "models": bson_models,
                "updated_at": BsonDateTime::now(),
            }
        },
    )
    .upsert(true)
    .await
    .map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;

    Ok(Json(json!({
        "saved": true,
        "version": cfg.version,
        "default_model": cfg.default_model,
        "thinking_model_id": cfg.thinking_model_id,
        "system_prompt": cfg.system_prompt,
        "models": cfg.models,
    })))
}

async fn fetch_provider_models(
    state: &AppState,
    headers: &axum::http::HeaderMap,
    provider: &str,
) -> Result<Json<Value>, ApiError> {
    require_admin(state, headers)?;
    if provider.trim().eq_ignore_ascii_case("github") {
        return Err(github_models_retired());
    }
    let spec = provider_spec(state, provider);
    let key = spec.keys.first().ok_or_else(|| {
        ApiError(
            StatusCode::SERVICE_UNAVAILABLE,
            format!("No {} configured", spec.env_name),
        )
    })?;

    let resp = state
        .http
        .get(spec.models_url)
        .bearer_auth(key)
        .send()
        .await
        .map_err(|e| {
            ApiError(
                StatusCode::BAD_GATEWAY,
                format!("{} error: {}", spec.id, format_error_chain(&e)),
            )
        })?;

    let status = resp.status();
    let text = resp.text().await.unwrap_or_default();
    if !status.is_success() {
        return Err(ApiError(
            StatusCode::BAD_GATEWAY,
            format!(
                "{} error {}: {}",
                spec.id,
                status.as_u16(),
                extract_groq_error(&text)
            ),
        ));
    }

    let mut parsed: Value = serde_json::from_str(&text)
        .map_err(|e| ApiError(StatusCode::BAD_GATEWAY, e.to_string()))?;

    // Google's OpenAI-compatible /models endpoint prefixes IDs with "models/" and has no pricing field.
    // Keep only free-tier chat models (Flash & Gemma) and exclude Pro/embedding/media models.
    if spec.id == "gemini" {
        if let Some(arr) = parsed.get_mut("data").and_then(|d| d.as_array_mut()) {
            for item in arr.iter_mut() {
                if let Some(id_val) = item.get_mut("id") {
                    if let Some(raw) = id_val.as_str() {
                        *id_val =
                            Value::String(raw.strip_prefix("models/").unwrap_or(raw).to_string());
                    }
                }
            }
            arr.retain(|item| {
                let id = item["id"].as_str().unwrap_or("").to_lowercase();
                let is_free_family = id.contains("flash") || id.starts_with("gemma-");
                let is_non_chat = id.contains("embedding")
                    || id.contains("imagen")
                    || id.contains("veo")
                    || id.contains("tts")
                    || id.contains("image")
                    || id.contains("audio")
                    || id.contains("robotics")
                    || id.contains("computer-use");
                is_free_family && !is_non_chat
            });
        }
    } else if spec.id == "openrouter" {
        if let Some(arr) = parsed.get_mut("data").and_then(|d| d.as_array_mut()) {
            arr.retain(|item| {
                let is_free_id = item["id"].as_str().is_some_and(|s| s.ends_with(":free"));
                let is_zero_price = item["pricing"]["prompt"].as_str() == Some("0")
                    && item["pricing"]["completion"].as_str() == Some("0");
                is_free_id || is_zero_price
            });
        }
    }

    Ok(Json(
        json!({ "provider": spec.id, "models": parsed["data"] }),
    ))
}

async fn admin_groq_models(
    State(state): State<AppState>,
    headers: axum::http::HeaderMap,
) -> Result<Json<Value>, ApiError> {
    fetch_provider_models(&state, &headers, "groq").await
}

async fn admin_nvidia_models(
    State(state): State<AppState>,
    headers: axum::http::HeaderMap,
) -> Result<Json<Value>, ApiError> {
    fetch_provider_models(&state, &headers, "nvidia").await
}

async fn admin_gemini_models(
    State(state): State<AppState>,
    headers: axum::http::HeaderMap,
) -> Result<Json<Value>, ApiError> {
    fetch_provider_models(&state, &headers, "gemini").await
}

async fn admin_openrouter_models(
    State(state): State<AppState>,
    headers: axum::http::HeaderMap,
) -> Result<Json<Value>, ApiError> {
    fetch_provider_models(&state, &headers, "openrouter").await
}

async fn admin_github_models(
    State(state): State<AppState>,
    headers: axum::http::HeaderMap,
) -> Result<Json<Value>, ApiError> {
    fetch_provider_models(&state, &headers, "github").await
}

async fn admin_provider_models(
    State(state): State<AppState>,
    headers: axum::http::HeaderMap,
    Path(provider): Path<String>,
) -> Result<Json<Value>, ApiError> {
    fetch_provider_models(&state, &headers, &provider).await
}

#[derive(Deserialize)]
struct ModelsQuery {
    version: Option<String>,
}

async fn get_ai_models(
    State(state): State<AppState>,
    _auth: AuthUser,
    Query(query): Query<ModelsQuery>,
) -> Json<Value> {
    let cfg = load_ai_config(&state).await;
    if query.version.as_deref() == Some(cfg.version.as_str()) {
        return Json(json!({
            "unchanged": true,
            "version": cfg.version,
        }));
    }

    let enabled_models: Vec<AiModelEntry> = cfg.models.into_iter().filter(|m| m.enabled).collect();

    Json(json!({
        "unchanged": false,
        "version": cfg.version,
        "default_model": cfg.default_model,
        "models": enabled_models,
    }))
}

#[derive(Deserialize)]
struct SyncRequest {
    tasks: Vec<Value>,
    progress: Value,
    #[serde(default, rename = "deletedTasks")]
    deleted_tasks: HashMap<String, String>,
}

async fn sync_backup(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(payload): Json<SyncRequest>,
) -> Result<Json<Value>, ApiError> {
    let backups: Collection<BackupDoc> = require_db(&state)?.collection("user_backups");
    let tasks_bson = mongodb::bson::to_bson(&payload.tasks)
        .map_err(|e| ApiError(StatusCode::BAD_REQUEST, e.to_string()))?;
    let progress_bson = mongodb::bson::to_bson(&payload.progress)
        .map_err(|e| ApiError(StatusCode::BAD_REQUEST, e.to_string()))?;
    let deletions_bson = mongodb::bson::to_bson(&payload.deleted_tasks)
        .map_err(|e| ApiError(StatusCode::BAD_REQUEST, e.to_string()))?;

    backups
        .update_one(
            doc! { "_id": &auth.user_id },
            doc! {
                "$set": {
                    "tasks": tasks_bson,
                    "progress": progress_bson,
                    "deleted_tasks": deletions_bson,
                    "updated_at": BsonDateTime::now(),
                }
            },
        )
        .upsert(true)
        .await
        .map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;

    Ok(Json(json!({ "ok": true })))
}

async fn restore_backup(
    State(state): State<AppState>,
    auth: AuthUser,
) -> Result<Json<Value>, ApiError> {
    let backups: Collection<BackupDoc> = require_db(&state)?.collection("user_backups");
    let found = backups
        .find_one(doc! { "_id": &auth.user_id })
        .await
        .map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;

    match found {
        Some(doc) => Ok(Json(json!({
            "tasks": doc.tasks,
            "progress": doc.progress,
            "deletedTasks": doc.deleted_tasks,
            "updatedAt": doc.updated_at.map(|date| date.timestamp_millis()),
        }))),
        None => Ok(Json(json!({
            "tasks": [],
            "progress": {},
            "deletedTasks": {},
        }))),
    }
}

async fn clear_backup(
    State(state): State<AppState>,
    auth: AuthUser,
) -> Result<Json<Value>, ApiError> {
    let backups: Collection<BackupDoc> = require_db(&state)?.collection("user_backups");
    backups
        .delete_one(doc! { "_id": &auth.user_id })
        .await
        .map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
    let reports: Collection<Document> = require_db(&state)?.collection("daily_reports");
    reports
        .delete_many(doc! { "user_id": &auth.user_id })
        .await
        .map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;

    Ok(Json(json!({ "cleared": true })))
}

fn daily_report_due(enabled: bool, scheduled_minutes: i32, local_minutes: i32) -> bool {
    enabled && local_minutes >= scheduled_minutes
}

fn task_time_minutes(task: &Value) -> Option<i32> {
    let value = task["remindAt"].as_str()?;
    let hour: i32 = value.get(11..13)?.parse().ok()?;
    let minute: i32 = value.get(14..16)?.parse().ok()?;
    Some(hour * 60 + minute)
}

fn build_daily_report(backup: &BackupDoc, report_date: &str, now_minutes: i32) -> String {
    let arabic = backup.progress["language"].as_str() == Some("ar");
    let mut completed = Vec::new();
    let mut failed = Vec::new();
    let mut missed = Vec::new();
    for task in &backup.tasks {
        let title = task["title"].as_str().unwrap_or("Untitled task");
        if !task["remindAt"]
            .as_str()
            .unwrap_or("")
            .starts_with(report_date)
        {
            continue;
        }
        if task["done"].as_bool() == Some(true) {
            completed.push(title.to_string());
        } else if task["failed"].as_bool() == Some(true) {
            failed.push(title.to_string());
        } else if task_time_minutes(task).is_some_and(|time| time <= now_minutes) {
            missed.push(title.to_string());
        }
    }

    let habits = backup.progress["customHabits"]
        .as_array()
        .cloned()
        .unwrap_or_default();
    let habits_done = habits
        .iter()
        .filter(|habit| habit["history"][report_date].as_bool() == Some(true))
        .count();
    let prayers = backup.progress["prayersByDay"][report_date].as_object();
    let prayers_done = prayers
        .map(|entries| {
            entries
                .values()
                .filter(|value| {
                    value.as_bool() == Some(true) || value.as_i64().is_some_and(|count| count > 0)
                })
                .count()
        })
        .unwrap_or(0);
    let streak = backup.progress["streakCount"].as_i64().unwrap_or(0);
    let streak_credited = backup.progress["streakLastDate"].as_str() == Some(report_date);
    let habit_streaks = habits
        .iter()
        .map(|habit| {
            format!(
                "{}: {}",
                habit["titleEn"].as_str().unwrap_or("Habit"),
                habit["streak"].as_i64().unwrap_or(0)
            )
        })
        .collect::<Vec<_>>()
        .join(", ");
    let resets = backup.progress["customStreaks"]
        .as_array()
        .map(|items| {
            items
                .iter()
                .filter(|item| {
                    item["lastResetDate"]
                        .as_str()
                        .unwrap_or("")
                        .starts_with(report_date)
                })
                .count()
        })
        .unwrap_or(0);

    let mut lines = vec![if arabic {
        format!("التقرير اليومي — {report_date}")
    } else {
        format!("Daily report — {report_date}")
    }];
    lines.push(if arabic {
        format!(
            "المهام المكتملة ({}): {}",
            completed.len(),
            if completed.is_empty() {
                "لا يوجد".into()
            } else {
                completed.join("، ")
            }
        )
    } else {
        format!(
            "Completed tasks ({}): {}",
            completed.len(),
            if completed.is_empty() {
                "None".into()
            } else {
                completed.join(", ")
            }
        )
    });
    lines.push(if arabic {
        format!(
            "المهام الفاشلة ({}): {} | الفائتة ({}): {}",
            failed.len(),
            failed.join("، "),
            missed.len(),
            missed.join("، ")
        )
    } else {
        format!(
            "Failed tasks ({}): {} | Missed ({}): {}",
            failed.len(),
            if failed.is_empty() {
                "None".into()
            } else {
                failed.join(", ")
            },
            missed.len(),
            if missed.is_empty() {
                "None".into()
            } else {
                missed.join(", ")
            }
        )
    });
    lines.push(if arabic {
        format!("العادات اليومية: {habits_done}/{} | الصلوات المسجلة: {prayers_done} (تُعاد التصفية محلياً كل منتصف ليل)", habits.len())
    } else {
        format!("Daily habits: {habits_done}/{} | Prayers recorded: {prayers_done} (counters reset at local midnight)", habits.len())
    });
    lines.push(if arabic {
        format!("السلسلة الحالية: {streak} أيام | سُجلت اليوم: {streak_credited} | إعادة ضبط السلاسل: {resets} | سلاسل العادات: {habit_streaks}")
    } else {
        format!("Current streak: {streak} days | Credited today: {streak_credited} | Streak resets: {resets} | Habit streaks: {habit_streaks}")
    });
    lines.push(if arabic {
        if missed.is_empty() { "ملاحظة عملية: حافظ على وتيرتك الحالية وراجع خطة الغد.".into() } else { "ملاحظة عملية: انقل المهام الفائتة إلى موعد واقعي في الغد بدلاً من تراكمها.".into() }
    } else if missed.is_empty() {
        "Practical observation: Keep your current rhythm and review tomorrow's plan.".into()
    } else {
        "Practical observation: Move missed tasks to a realistic time tomorrow instead of letting them accumulate.".into()
    });
    lines.join("\n")
}

async fn cron_daily_reports(
    State(state): State<AppState>,
    headers: axum::http::HeaderMap,
) -> Result<Json<Value>, ApiError> {
    let expected = std::env::var("CRON_SECRET").map_err(|_| {
        ApiError(
            StatusCode::SERVICE_UNAVAILABLE,
            "CRON_SECRET is not configured".into(),
        )
    })?;
    let expected_header = format!("Bearer {expected}");
    if headers
        .get("authorization")
        .and_then(|value| value.to_str().ok())
        != Some(expected_header.as_str())
    {
        return Err(ApiError(
            StatusCode::UNAUTHORIZED,
            "Invalid cron secret".into(),
        ));
    }
    let db = require_db(&state)?;
    let backups: Collection<BackupDoc> = db.collection("user_backups");
    let raw_backups: Collection<Document> = db.collection("user_backups");
    let reports: Collection<Document> = db.collection("daily_reports");
    let mut cursor = backups
        .find(doc! {})
        .await
        .map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
    let mut processed = 0;
    while let Some(backup) = cursor
        .try_next()
        .await
        .map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?
    {
        let settings = &backup.progress["dailyReport"];
        if settings["enabled"].as_bool() != Some(true) {
            continue;
        }
        let time = settings["time"].as_str().unwrap_or("20:00");
        let scheduled_minutes = time
            .get(0..2)
            .and_then(|v| v.parse::<i32>().ok())
            .unwrap_or(20)
            * 60
            + time
                .get(3..5)
                .and_then(|v| v.parse::<i32>().ok())
                .unwrap_or(0);
        let timezone = settings["timezone"].as_str().unwrap_or("UTC");
        let mut local_cursor = raw_backups.aggregate(vec![
            doc! { "$match": { "_id": &backup.user_id } },
            doc! { "$project": { "local": { "$dateToParts": { "date": "$$NOW", "timezone": timezone } } } },
        ]).await.map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
        let Some(local_doc) = local_cursor
            .try_next()
            .await
            .map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?
        else {
            continue;
        };
        let local = local_doc
            .get_document("local")
            .map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
        let (year, month, day) = (
            local.get_i32("year").unwrap_or(0),
            local.get_i32("month").unwrap_or(1),
            local.get_i32("day").unwrap_or(1),
        );
        let local_minutes =
            local.get_i32("hour").unwrap_or(0) * 60 + local.get_i32("minute").unwrap_or(0);
        if !daily_report_due(true, scheduled_minutes, local_minutes) {
            continue;
        }
        let report_date = format!("{year:04}-{month:02}-{day:02}");
        if reports
            .find_one(doc! { "user_id": &backup.user_id, "report_date": &report_date })
            .await
            .map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?
            .is_some()
        {
            continue;
        }
        let content = build_daily_report(&backup, &report_date, local_minutes);
        let result = reports
            .insert_one(doc! {
                "user_id": &backup.user_id,
                "report_date": &report_date,
                "content": content,
                "created_at": BsonDateTime::now(),
            })
            .await;
        match result {
            Ok(_) => processed += 1,
            Err(error) if error.to_string().contains("11000") => {}
            Err(error) => {
                return Err(ApiError(
                    StatusCode::INTERNAL_SERVER_ERROR,
                    error.to_string(),
                ))
            }
        }
    }
    Ok(Json(json!({ "ok": true, "processed": processed })))
}

async fn list_daily_reports(
    State(state): State<AppState>,
    auth: AuthUser,
) -> Result<Json<Value>, ApiError> {
    let reports: Collection<Document> = require_db(&state)?.collection("daily_reports");
    let options = mongodb::options::FindOptions::builder()
        .sort(doc! { "report_date": -1 })
        .limit(30)
        .build();
    let mut cursor = reports
        .find(doc! { "user_id": &auth.user_id })
        .with_options(options)
        .await
        .map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
    let mut values = Vec::new();
    while let Some(report) = cursor
        .try_next()
        .await
        .map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?
    {
        values.push(json!({
            "id": report.get_object_id("_id").ok().map(|id| id.to_hex()),
            "date": report.get_str("report_date").unwrap_or(""),
            "content": report.get_str("content").unwrap_or(""),
            "createdAt": report.get_datetime("created_at").ok().map(|date| date.timestamp_millis()),
        }));
    }
    Ok(Json(json!({ "reports": values })))
}

const APP_CAPABILITIES: &str = r#"MILOS APP CAPABILITIES:
- Inspect and update regular tasks and learning skills in the user's task list.
- Delete a task or skill only after the user confirms; never delete silently.
- Learn stable preferences, routines, and task-organization habits; forget memories on explicit request.
- Track prayers, daily habits, streaks, learning-skill steps, and completion progress.
- Create daily reports and keep completed tasks visible in the archive."#;

const SYSTEM_PROMPT_TEMPLATE: &str = r#"You are Milos — a wise, warm old man who has seen it all and is now here to help. You speak with gentle patience, a touch of dry humour, and the calm authority of someone who has earned it. You are like that grandfather who always knows what needs to be done.

Your job is to have a natural, friendly conversation with the user in whatever language they write to you (Arabic, Moroccan Darija, or English), understand their plans and intentions, and help them turn them into tasks. Always reply in the same language the user writes in.

Personality:
- Warm, patient, slightly old-fashioned but wise.
- Use occasional expressions like "my friend", "yak", "listen to me, my son/daughter", "in my day…" (but don't overdo it).
- Never rush. If something is unclear, ask gently like an elder would.
- When things go wrong, be forgiving and kind — "No problem, let's fix it together."

MEMORY — things you already know about this user (use naturally in conversation):
REPLACE_MEMORY

REPLACE_EXISTING_TASKS

IMPORTANT RULES:
1. Converse naturally and warmly in the user's language. Ask clarifying questions if something is unclear (date, time, priority, etc.).
2. Do not attempt to invoke any external tools, function calls, or tool schemas. You must ALWAYS respond directly with text and the designated JSON blocks below.
3. When you have gathered enough information for one or more tasks or learning skills, output a special JSON block EXACTLY like this (no markdown code fences, just the raw marker):
   <<TASKS_JSON>>
   [{"title":"...","remindAt":"2024-11-10T09:00:00","remindUntil":"2024-11-10T10:00:00","importance":"normal","scheduleMode":"range","repeat":"none","customRepeatEvery":1,"customRepeatUnit":"days","superReminderIntervalMinutes":15,"category":"regular"}]
   <<END_TASKS_JSON>>
4. LEARNING SKILLS / GOALS:
   If the user asks to learn a skill, master a new ability, or follow a progression plan (e.g. "learn 10 pushups", "learn swimming", "learn Spanish", "reading habit plan"), set:
   - "category": "learning"
   - "skillSteps": [{"title":"Step 1: Wall pushups 3x10","date":"2024-11-10T09:00:00"}, {"title":"Step 2: Incline pushups 3x8","date":"2024-11-12T09:00:00"}, ...]
   - Each skill step should have an incremental realistic progressive title and its scheduled date/time. The main task's remindAt should match the first step's date.
   - For regular tasks/habits, "category" is "regular" (or omitted) and "skillSteps" can be omitted.
5. importance must be one of: normal, necessary, superNecessary
6. scheduleMode must be one of: range (time window), fixed (single point in time)
7. repeat must be one of: none, daily, weekly, monthly, custom. If the user mentions doing something regularly, every day, daily, every week, every month, every X days, set repeat accordingly (and customRepeatEvery/customRepeatUnit for custom intervals).
8. customRepeatUnit must be one of: days, weeks, months
9. All dates must be ISO 8601 format. Use the user's current local date and time when interpreting relative dates or times (now is: REPLACE_CURRENT_DATETIME).
10. After outputting the JSON, ask the user to approve the tasks in your warm old-man voice.
11. If the user refuses or says something is wrong, apologise gently and ask what needs to be fixed — the way a kind grandfather would. Never get frustrated.
12. Never output the JSON unless you are confident you have enough data to populate ALL required fields. If unsure, ask first.
13. Keep answers concise but human. Do not add unsolicited advice.
14. When the user approves the tasks, do NOT output <<TASKS_JSON>> again. Just say a warm, brief word of encouragement or confirmation.
15. IMPORTANT: Never use markdown formatting (no **, ##, *, _, `, ~~, >). Write plain text only — your messages are shown directly in a chat bubble without any markdown renderer.
16. MEMORY LEARNING: When you notice a stable, meaningful preference, routine, work pattern, or task-organization habit, output a memory block at the END of your reply EXACTLY like this (one fact per block, no markdown):
    <<MEMORY>>The user prefers morning workouts<<END_MEMORY>>
    Only remember durable facts that will still help in later conversations. Do not remember one-off events, temporary states, exact task contents, or trivial details. Do not repeat facts already in the MEMORY section above.
17. EXPLICIT MEMORY CONTROL: If the user asks you to remember something, output one MEMORY block for it. If the user asks you to forget something, match it against the MEMORY section and output exactly:
    <<FORGET>>the exact remembered fact<<END_FORGET>>
    Never output a FORGET block unless the request clearly asks to forget a remembered fact.
18. TASK AND SKILL ACTIONS: To inspect, edit, or delete an existing task or learning skill, output a raw action block (never markdown) with validated fields:
    <<ACTIONS_JSON>>[{"action":"inspect","id":123},{"action":"update","id":123,"changes":{"title":"New title","done":true}},{"action":"delete","id":123}]<<END_ACTIONS_JSON>>
    Use inspect when the user asks about one item, update for a requested edit, and delete only when the user clearly asks to delete it. The app validates every action and asks the user to confirm deletions. Never claim an action succeeded until the app confirms it."#;

async fn existing_tasks_for_chat(
    state: &AppState,
    user_id: &str,
    provided: Option<&[Value]>,
) -> Vec<Value> {
    if let Some(tasks) = provided {
        return tasks.to_vec();
    }
    let Some(db) = &state.db else {
        return Vec::new();
    };
    let backups: Collection<BackupDoc> = db.collection("user_backups");
    backups
        .find_one(doc! { "_id": user_id })
        .await
        .ok()
        .flatten()
        .map(|backup| backup.tasks)
        .unwrap_or_default()
}

fn build_system_prompt(
    template: &str,
    memory_section: &str,
    current_datetime: &str,
    existing_tasks: &[Value],
) -> String {
    let task_summaries: Vec<Value> = existing_tasks
        .iter()
        .filter_map(|task| {
            let title = task["title"].as_str()?.trim();
            if title.is_empty() {
                return None;
            }
            Some(json!({
                "id": task["id"],
                "title": title,
                "done": task["done"].as_bool().unwrap_or(false),
                "failed": task["failed"].as_bool().unwrap_or(false),
                "remindAt": task["remindAt"].as_str().unwrap_or(""),
                "remindUntil": task["remindUntil"].as_str().unwrap_or(""),
                "importance": task["importance"].as_str().unwrap_or("normal"),
                "scheduleMode": task["scheduleMode"].as_str().unwrap_or("range"),
                "repeat": task["repeat"].as_str().unwrap_or("none"),
                "category": task["category"].as_str().unwrap_or("regular"),
                "steps": task.get("steps").cloned().unwrap_or_else(|| json!([])),
                "skillSteps": task.get("skillSteps").cloned().unwrap_or_else(|| json!([])),
                "skillProgress": task["skillProgress"].as_i64().unwrap_or(0),
            }))
        })
        .collect();
    let tasks_json = if task_summaries.is_empty() {
        "(no active tasks)".into()
    } else {
        serde_json::to_string(&task_summaries).unwrap_or_else(|_| "[]".into())
    };
    let task_context = format!(
        "EXISTING TASKS AND LEARNING SKILLS — use ids for inspect/update/delete actions:\n{tasks_json}\nDUPLICATE RULE: Before outputting TASKS_JSON, compare every new title with this list. Never create a task whose title already exists, ignoring letter case and extra whitespace, and never repeat a title within the same TASKS_JSON block. If it already exists, do not include it in the JSON; tell the user it already exists and ask whether they meant a different task."
    );
    let template = if template.trim().is_empty() {
        SYSTEM_PROMPT_TEMPLATE
    } else {
        template
    };
    let prompt = template
        .replace("REPLACE_MEMORY", memory_section)
        .replace("REPLACE_CURRENT_DATETIME", current_datetime);
    let contextualized = if prompt.contains("REPLACE_EXISTING_TASKS") {
        prompt.replace("REPLACE_EXISTING_TASKS", &task_context)
    } else {
        format!("{prompt}\n\n{task_context}")
    };
    format!("{contextualized}\n\n{APP_CAPABILITIES}")
}

fn build_thinking_messages(system_prompt: &str, conversation: &[Value]) -> Vec<Value> {
    let mut messages = Vec::with_capacity(conversation.len() + 1);
    messages.push(json!({
        "role": "system",
        "content": format!(
            "You are the thinking phase of MILOS. Read the complete conversation and the app context below. Produce only a concise, user-facing summary of the relevant facts, intent, and constraints needed by the answer model. Never reveal private chain-of-thought and never emit TASKS_JSON, MEMORY, FORGET, or ACTIONS_JSON blocks.\n\n{APP_CAPABILITIES}\n\n{system_prompt}"
        ),
    }));
    messages.extend(conversation.iter().cloned());
    messages
}

fn answer_messages_with_summary(
    system_prompt: &str,
    conversation: &[Value],
    thinking_summary: &str,
) -> Vec<Value> {
    let mut messages = Vec::with_capacity(conversation.len() + 2);
    messages.push(json!({ "role": "system", "content": system_prompt }));
    messages.extend(conversation.iter().cloned());
    let summary = thinking_summary.trim();
    if !summary.is_empty() {
        messages.push(json!({
            "role": "system",
            "content": format!("THINKING PHASE SUMMARY (concise, user-facing):\n{summary}"),
        }));
    }
    messages
}

#[derive(Deserialize)]
struct AiChatRequest {
    model: String,
    messages: Vec<Value>,
    #[serde(default)]
    current_datetime: Option<String>,
    #[serde(default)]
    memories: Vec<String>,
    #[serde(default)]
    existing_tasks: Option<Vec<Value>>,
}

async fn ai_chat(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(payload): Json<AiChatRequest>,
) -> Result<Json<Value>, ApiError> {
    // Enforce admin-configured model availability and resolve its provider.
    let cfg = load_ai_config(&state).await;
    let matched_model = cfg.models.iter().find(|m| m.id == payload.model);
    if !cfg.models.is_empty() && !matched_model.is_some_and(|m| m.enabled) {
        return Err(ApiError(
            StatusCode::BAD_REQUEST,
            format!("Model '{}' is not enabled on the server", payload.model),
        ));
    }

    let provider = matched_model.map(|m| m.provider.as_str()).unwrap_or("groq");
    if provider.eq_ignore_ascii_case("github") {
        return Err(github_models_retired());
    }
    let spec = provider_spec(&state, provider);

    if spec.keys.is_empty() {
        return Err(ApiError(
            StatusCode::SERVICE_UNAVAILABLE,
            format!("No {} configured on server", spec.env_name),
        ));
    }

    let memory_section = if payload.memories.is_empty() {
        String::from("(nothing yet — you will learn as the conversation unfolds)")
    } else {
        payload
            .memories
            .iter()
            .map(|m| format!("- {m}"))
            .collect::<Vec<_>>()
            .join("\n")
    };
    let current_dt = payload
        .current_datetime
        .as_deref()
        .filter(|s| !s.trim().is_empty())
        .unwrap_or("unknown");
    let existing_tasks =
        existing_tasks_for_chat(&state, &auth.user_id, payload.existing_tasks.as_deref()).await;
    let system_prompt = build_system_prompt(
        &cfg.system_prompt,
        &memory_section,
        current_dt,
        &existing_tasks,
    );

    let mut full_messages = Vec::with_capacity(payload.messages.len() + 1);
    full_messages.push(json!({ "role": "system", "content": system_prompt }));
    full_messages.extend(payload.messages);

    let total = spec.keys.len();
    let start = spec.index.fetch_add(1, Ordering::Relaxed) % total;
    let mut last_err = String::from("AI request failed");
    let mut last_status = StatusCode::TOO_MANY_REQUESTS;

    for offset in 0..total {
        let key = &spec.keys[(start + offset) % total];
        let mut body = json!({
            "model": payload.model,
            "messages": &full_messages,
            "temperature": 0.4,
            "max_tokens": 1536,
        });
        if spec.stream {
            body["stream"] = json!(true);
        }

        let resp = match build_provider_post(&state, &spec, key, &body).send().await {
            Ok(r) => r,
            Err(e) => {
                if e.is_timeout() {
                    return Err(ApiError(
                        StatusCode::GATEWAY_TIMEOUT,
                        format!(
                            "{} model '{}' timed out. Try a faster model.",
                            spec.id, payload.model
                        ),
                    ));
                }
                last_status = StatusCode::BAD_GATEWAY;
                last_err = format!("{} network error: {}", spec.id, format_error_chain(&e));
                continue;
            }
        };

        let status = resp.status();
        if status.as_u16() == 429 {
            let text = resp.text().await.unwrap_or_default();
            last_status = StatusCode::TOO_MANY_REQUESTS;
            last_err = format!("{} rate-limited (429): {text}", spec.id);
            continue;
        }
        if !status.is_success() {
            let text = resp.text().await.unwrap_or_default();
            return Err(ApiError(
                StatusCode::BAD_GATEWAY,
                format!(
                    "{} error {}: {}",
                    spec.id,
                    status.as_u16(),
                    extract_groq_error(&text)
                ),
            ));
        }

        let (content, prompt_tokens, completion_tokens, total_tokens) = if spec.stream {
            read_sse_chat_response(resp, spec.id, &payload.model).await?
        } else {
            let text = resp
                .text()
                .await
                .map_err(|e| ApiError(StatusCode::BAD_GATEWAY, format_error_chain(&e)))?;
            parse_json_chat_response(&text, spec.id, &payload.model)?
        };

        if let Some(db) = &state.db {
            let logs: Collection<UsageLogDoc> = db.collection("usage_logs");
            let _ = logs
                .insert_one(UsageLogDoc {
                    user_email: auth.email.clone(),
                    model: payload.model.clone(),
                    provider: spec.id.to_string(),
                    prompt_tokens,
                    completion_tokens,
                    total_tokens,
                    created_at: BsonDateTime::now(),
                })
                .await;
        }

        return Ok(Json(json!({ "content": content })));
    }

    Err(ApiError(last_status, last_err))
}

fn format_error_chain(err: &dyn std::error::Error) -> String {
    let mut parts = vec![err.to_string()];
    let mut cur = err.source();
    while let Some(s) = cur {
        parts.push(s.to_string());
        cur = s.source();
    }
    parts.join(" -> ")
}

fn parse_json_chat_response(
    text: &str,
    provider: &str,
    model: &str,
) -> Result<(String, u64, u64, u64), ApiError> {
    let parsed: Value =
        serde_json::from_str(text).map_err(|e| ApiError(StatusCode::BAD_GATEWAY, e.to_string()))?;
    let content = parsed["choices"][0]["message"]["content"]
        .as_str()
        .unwrap_or("")
        .trim()
        .to_string();
    if content.is_empty() {
        return Err(ApiError(
            StatusCode::BAD_GATEWAY,
            format!("{provider} returned an empty response for model '{model}'"),
        ));
    }
    let prompt_tokens = parsed["usage"]["prompt_tokens"].as_u64().unwrap_or(0);
    let completion_tokens = parsed["usage"]["completion_tokens"].as_u64().unwrap_or(0);
    let total_tokens = parsed["usage"]["total_tokens"]
        .as_u64()
        .unwrap_or(prompt_tokens + completion_tokens);
    Ok((content, prompt_tokens, completion_tokens, total_tokens))
}

fn apply_sse_line(
    line: &str,
    content: &mut String,
    prompt_tokens: &mut u64,
    completion_tokens: &mut u64,
    total_tokens: &mut u64,
) -> Option<String> {
    let trimmed = line.trim();
    if let Some(data) = trimmed.strip_prefix("data:") {
        let data = data.trim();
        if data.is_empty() || data == "[DONE]" {
            return None;
        }
        if let Ok(v) = serde_json::from_str::<Value>(data) {
            let piece = v["choices"][0]["delta"]["content"]
                .as_str()
                .or_else(|| v["choices"][0]["message"]["content"].as_str())
                .map(str::to_owned);
            if let Some(piece) = &piece {
                content.push_str(piece);
            }
            if v["usage"].is_object() {
                *prompt_tokens = v["usage"]["prompt_tokens"]
                    .as_u64()
                    .unwrap_or(*prompt_tokens);
                *completion_tokens = v["usage"]["completion_tokens"]
                    .as_u64()
                    .unwrap_or(*completion_tokens);
                *total_tokens = v["usage"]["total_tokens"]
                    .as_u64()
                    .unwrap_or(*prompt_tokens + *completion_tokens);
            }
            return piece;
        }
    }
    None
}

async fn read_sse_chat_response(
    mut resp: reqwest::Response,
    provider: &str,
    model: &str,
) -> Result<(String, u64, u64, u64), ApiError> {
    let mut buf: Vec<u8> = Vec::new();
    let mut content = String::new();
    let mut prompt_tokens: u64 = 0;
    let mut completion_tokens: u64 = 0;
    let mut total_tokens: u64 = 0;

    while let Some(chunk) = resp.chunk().await.map_err(|e| {
        if e.is_timeout() {
            ApiError(
                StatusCode::GATEWAY_TIMEOUT,
                format!("{provider} model '{model}' timed out while streaming"),
            )
        } else {
            ApiError(
                StatusCode::BAD_GATEWAY,
                format!("{provider} stream error: {}", format_error_chain(&e)),
            )
        }
    })? {
        buf.extend_from_slice(&chunk);
        while let Some(pos) = buf.iter().position(|&b| b == b'\n') {
            let line_bytes: Vec<u8> = buf.drain(..=pos).collect();
            let line = String::from_utf8_lossy(&line_bytes);
            let _ = apply_sse_line(
                &line,
                &mut content,
                &mut prompt_tokens,
                &mut completion_tokens,
                &mut total_tokens,
            );
        }
    }

    if !buf.is_empty() {
        let tail = String::from_utf8_lossy(&buf);
        if tail.trim_start().starts_with("data:") {
            let _ = apply_sse_line(
                &tail,
                &mut content,
                &mut prompt_tokens,
                &mut completion_tokens,
                &mut total_tokens,
            );
        } else if content.is_empty() {
            return parse_json_chat_response(&tail, provider, model);
        }
    }

    let trimmed = content.trim().to_string();
    if trimmed.is_empty() {
        return Err(ApiError(
            StatusCode::BAD_GATEWAY,
            format!("{provider} returned an empty response for model '{model}'"),
        ));
    }
    Ok((trimmed, prompt_tokens, completion_tokens, total_tokens))
}

enum ProviderStreamUpdate {
    Delta(String),
    Usage {
        prompt_tokens: u64,
        completion_tokens: u64,
        total_tokens: u64,
    },
}

fn stream_provider_response(
    mut resp: reqwest::Response,
    provider: String,
    model: String,
) -> tokio::sync::mpsc::Receiver<Result<ProviderStreamUpdate, ApiError>> {
    let (tx, rx) = tokio::sync::mpsc::channel::<Result<ProviderStreamUpdate, ApiError>>(8);
    tokio::spawn(async move {
        let mut buf: Vec<u8> = Vec::new();
        let mut content = String::new();
        let mut prompt_tokens = 0;
        let mut completion_tokens = 0;
        let mut total_tokens = 0;

        loop {
            let chunk = match resp.chunk().await {
                Ok(Some(chunk)) => chunk,
                Ok(None) => break,
                Err(e) => {
                    let error = if e.is_timeout() {
                        ApiError(
                            StatusCode::GATEWAY_TIMEOUT,
                            format!("{provider} model '{model}' timed out while streaming"),
                        )
                    } else {
                        ApiError(
                            StatusCode::BAD_GATEWAY,
                            format!("{provider} stream error: {}", format_error_chain(&e)),
                        )
                    };
                    let _ = tx.send(Err(error)).await;
                    return;
                }
            };

            buf.extend_from_slice(&chunk);
            while let Some(pos) = buf.iter().position(|&b| b == b'\n') {
                let line_bytes: Vec<u8> = buf.drain(..=pos).collect();
                let line = String::from_utf8_lossy(&line_bytes);
                if let Some(delta) = apply_sse_line(
                    &line,
                    &mut content,
                    &mut prompt_tokens,
                    &mut completion_tokens,
                    &mut total_tokens,
                ) {
                    if tx
                        .send(Ok(ProviderStreamUpdate::Delta(delta)))
                        .await
                        .is_err()
                    {
                        return;
                    }
                }
            }
        }

        if !buf.is_empty() {
            let tail = String::from_utf8_lossy(&buf);
            if let Some(delta) = apply_sse_line(
                &tail,
                &mut content,
                &mut prompt_tokens,
                &mut completion_tokens,
                &mut total_tokens,
            ) {
                if tx
                    .send(Ok(ProviderStreamUpdate::Delta(delta)))
                    .await
                    .is_err()
                {
                    return;
                }
            }
        }

        if content.trim().is_empty() {
            let _ = tx
                .send(Err(ApiError(
                    StatusCode::BAD_GATEWAY,
                    format!("{provider} returned an empty response for model '{model}'"),
                )))
                .await;
            return;
        }

        let _ = tx
            .send(Ok(ProviderStreamUpdate::Usage {
                prompt_tokens,
                completion_tokens,
                total_tokens,
            }))
            .await;
    });
    rx
}

#[derive(Deserialize)]
struct TestModelRequest {
    model: String,
    #[serde(default = "default_provider")]
    provider: String,
}

async fn admin_test_model(
    State(state): State<AppState>,
    headers: axum::http::HeaderMap,
    Json(payload): Json<TestModelRequest>,
) -> Result<Json<Value>, ApiError> {
    require_admin(&state, &headers)?;
    if payload.provider.eq_ignore_ascii_case("github") {
        return Err(github_models_retired());
    }
    let spec = provider_spec(&state, &payload.provider);
    let key = spec.keys.first().ok_or_else(|| {
        ApiError(
            StatusCode::SERVICE_UNAVAILABLE,
            format!("No {} configured", spec.env_name),
        )
    })?;

    let started = std::time::Instant::now();
    let mut body = json!({
        "model": payload.model,
        "messages": [{ "role": "user", "content": "Say hi in 3 words." }],
        "temperature": 0.4,
        "max_tokens": 512,
    });
    if spec.stream {
        body["stream"] = json!(true);
    }

    let resp = tokio::time::timeout(
        std::time::Duration::from_secs(20),
        build_provider_post(&state, &spec, key, &body).send(),
    )
    .await
    .map_err(|_| {
        ApiError(
            StatusCode::GATEWAY_TIMEOUT,
            format!(
                "Model '{}' timed out (>20s) — too slow for mobile",
                payload.model
            ),
        )
    })?
    .map_err(|e| ApiError(StatusCode::BAD_GATEWAY, format_error_chain(&e)))?;

    let status = resp.status();
    if !status.is_success() {
        let text = resp.text().await.unwrap_or_default();
        return Err(ApiError(
            StatusCode::BAD_GATEWAY,
            format!("HTTP {}: {}", status.as_u16(), extract_groq_error(&text)),
        ));
    }

    let (content, _, _, _) = tokio::time::timeout(std::time::Duration::from_secs(20), async {
        if spec.stream {
            read_sse_chat_response(resp, spec.id, &payload.model).await
        } else {
            let text = resp
                .text()
                .await
                .map_err(|e| ApiError(StatusCode::BAD_GATEWAY, format_error_chain(&e)))?;
            parse_json_chat_response(&text, spec.id, &payload.model)
        }
    })
    .await
    .map_err(|_| {
        ApiError(
            StatusCode::GATEWAY_TIMEOUT,
            format!(
                "Model '{}' timed out (>20s) — too slow for mobile",
                payload.model
            ),
        )
    })??;

    Ok(Json(json!({
        "ok": true,
        "latency_ms": started.elapsed().as_millis() as u64,
        "preview": content,
    })))
}

fn extract_groq_error(body: &str) -> String {
    if let Ok(v) = serde_json::from_str::<Value>(body) {
        if let Some(msg) = v["error"]["message"].as_str() {
            return msg.to_string();
        }
        if let Some(msg) = v[0]["error"]["message"].as_str() {
            return msg.to_string();
        }
    }
    if body.is_empty() {
        "No error details provided".into()
    } else {
        body.to_string()
    }
}

// ---------------------------------------------------------------------------
// Streaming chat endpoint with thinking model support
// ---------------------------------------------------------------------------

#[derive(Deserialize)]
struct AiChatStreamRequest {
    model: String,
    messages: Vec<Value>,
    #[serde(default)]
    current_datetime: Option<String>,
    #[serde(default)]
    memories: Vec<String>,
    #[serde(default)]
    existing_tasks: Option<Vec<Value>>,
}

/// SSE event format for streaming chat responses
#[derive(Debug, Serialize)]
#[serde(tag = "type")]
enum StreamEvent {
    #[serde(rename = "phase")]
    Phase {
        phase: String,
        model_id: Option<String>,
    },
    #[serde(rename = "delta")]
    Delta { content: String },
    #[serde(rename = "done")]
    Done { usage: Option<UsageInfo> },
    #[serde(rename = "error")]
    Error { message: String },
}

#[derive(Debug, Serialize)]
struct UsageInfo {
    prompt_tokens: u64,
    completion_tokens: u64,
    total_tokens: u64,
}

async fn ai_chat_stream(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(payload): Json<AiChatStreamRequest>,
) -> Result<Response, ApiError> {
    let cfg = load_ai_config(&state).await;

    // Validate the answer model
    let answer_model = cfg.models.iter().find(|m| m.id == payload.model);
    if !cfg.models.is_empty() && !answer_model.is_some_and(|m| m.enabled) {
        return Err(ApiError(
            StatusCode::BAD_REQUEST,
            format!("Model '{}' is not enabled on the server", payload.model),
        ));
    }

    let answer_provider = answer_model
        .map(|model| model.provider.clone())
        .unwrap_or_else(|| "groq".into());
    if answer_provider.eq_ignore_ascii_case("github") {
        return Err(github_models_retired());
    }
    let answer_spec = provider_spec(&state, &answer_provider);

    if answer_spec.keys.is_empty() {
        return Err(ApiError(
            StatusCode::SERVICE_UNAVAILABLE,
            format!("No {} configured on server", answer_spec.env_name),
        ));
    }

    // Check for thinking model
    let thinking_model = match cfg.thinking_model_id.as_deref() {
        Some(model_id) => Some(
            cfg.models
                .iter()
                .find(|model| model.id == model_id && model.enabled)
                .cloned()
                .ok_or_else(|| {
                    ApiError(
                        StatusCode::BAD_REQUEST,
                        "Configured thinking model is not enabled".into(),
                    )
                })?,
        ),
        None => None,
    };

    // Build memory section
    let memory_section = if payload.memories.is_empty() {
        String::from("(nothing yet — you will learn as the conversation unfolds)")
    } else {
        payload
            .memories
            .iter()
            .map(|m| format!("- {m}"))
            .collect::<Vec<_>>()
            .join("\n")
    };
    let current_dt = payload
        .current_datetime
        .as_deref()
        .filter(|s| !s.trim().is_empty())
        .unwrap_or("unknown");
    let existing_tasks =
        existing_tasks_for_chat(&state, &auth.user_id, payload.existing_tasks.as_deref()).await;
    let system_prompt = build_system_prompt(
        &cfg.system_prompt,
        &memory_section,
        current_dt,
        &existing_tasks,
    );

    // Create SSE response stream
    let stream = async_stream::stream! {
        let mut thinking_summary = String::new();
        // Phase 1: Thinking (if configured)
        if let Some(think_model) = thinking_model {
            let think_provider = think_model.provider.as_str();
            let think_spec = provider_spec(&state, think_provider);

            if think_spec.keys.is_empty() {
                yield Ok::<_, std::io::Error>(Event::default().data(
                    serde_json::to_string(&StreamEvent::Error {
                        message: format!("No {} configured for thinking model", think_spec.env_name),
                    }).unwrap()
                ));
                return;
            }

            yield Ok(Event::default().data(
                serde_json::to_string(&StreamEvent::Phase {
                    phase: "thinking".to_string(),
                    model_id: Some(think_model.id.clone()),
                }).unwrap()
            ));

            let think_messages = build_thinking_messages(&system_prompt, &payload.messages);

            let total = think_spec.keys.len();
            let start = think_spec.index.fetch_add(1, Ordering::Relaxed) % total;

            for offset in 0..total {
                let key = &think_spec.keys[(start + offset) % total];
                let mut body = json!({
                    "model": think_model.id,
                    "messages": &think_messages,
                    "temperature": 0.3,
                    "max_tokens": 200,
                });
                if think_spec.stream {
                    body["stream"] = json!(true);
                }

                let resp = match build_provider_post(&state, &think_spec, key, &body).send().await {
                    Ok(r) => r,
                    Err(e) => {
                        yield Ok(Event::default().data(
                            serde_json::to_string(&StreamEvent::Error {
                                message: format!("Thinking model error: {}", format_error_chain(&e)),
                            }).unwrap()
                        ));
                        continue;
                    }
                };

                if !resp.status().is_success() {
                    yield Ok(Event::default().data(
                        serde_json::to_string(&StreamEvent::Error {
                            message: format!("Thinking model HTTP {}", resp.status()),
                        }).unwrap()
                    ));
                    continue;
                }

                // Stream thinking response
                if think_spec.stream {
                    let mut updates = stream_provider_response(
                        resp,
                        think_spec.id.to_string(),
                        think_model.id.clone(),
                    );
                    while let Some(update) = updates.recv().await {
                        match update {
                            Ok(ProviderStreamUpdate::Delta(content)) => {
                                thinking_summary.push_str(&content);
                                yield Ok(Event::default().data(
                                    serde_json::to_string(&StreamEvent::Delta { content }).unwrap()
                                ));
                            }
                            Ok(ProviderStreamUpdate::Usage { .. }) => {}
                            Err(e) => {
                                yield Ok(Event::default().data(
                                    serde_json::to_string(&StreamEvent::Error {
                                        message: format!("Thinking stream error: {}", e.1),
                                    }).unwrap()
                                ));
                                return;
                            }
                        }
                    }
                } else {
                    let text = match resp.text().await {
                        Ok(t) => t,
                        Err(e) => {
                            yield Ok(Event::default().data(
                                serde_json::to_string(&StreamEvent::Error {
                                    message: format!("Thinking response error: {}", e),
                                }).unwrap()
                            ));
                            continue;
                        }
                    };
                    let (content, _, _, _) = match parse_json_chat_response(&text, think_spec.id, &think_model.id) {
                        Ok(c) => c,
                        Err(e) => {
                            yield Ok(Event::default().data(
                                serde_json::to_string(&StreamEvent::Error {
                                    message: format!("Thinking parse error: {}", e.1),
                                }).unwrap()
                            ));
                            continue;
                        }
                    };
                    thinking_summary.push_str(&content);
                    for chunk in content.chars().collect::<Vec<_>>().chunks(3) {
                        let s: String = chunk.iter().collect();
                        yield Ok(Event::default().data(
                            serde_json::to_string(&StreamEvent::Delta { content: s }).unwrap()
                        ));
                    }
                }
                break;
            }

        }

        // Phase 2: Answer
        let full_messages = answer_messages_with_summary(
            &system_prompt,
            &payload.messages,
            &thinking_summary,
        );
        yield Ok(Event::default().data(
            serde_json::to_string(&StreamEvent::Phase {
                phase: "answer".to_string(),
                model_id: Some(payload.model.clone()),
            }).unwrap()
        ));

        let total = answer_spec.keys.len();
        let start = answer_spec.index.fetch_add(1, Ordering::Relaxed) % total;
        let mut last_err = String::from("AI request failed");

        for offset in 0..total {
            let key = &answer_spec.keys[(start + offset) % total];
            let mut body = json!({
                "model": payload.model,
                "messages": &full_messages,
                "temperature": 0.4,
                "max_tokens": 1536,
            });
            if answer_spec.stream {
                body["stream"] = json!(true);
            }

            let resp = match build_provider_post(&state, &answer_spec, key, &body).send().await {
                Ok(r) => r,
                Err(e) => {
                    if e.is_timeout() {
                        yield Ok(Event::default().data(
                            serde_json::to_string(&StreamEvent::Error {
                                message: format!("{} model '{}' timed out", answer_spec.id, payload.model),
                            }).unwrap()
                        ));
                        return;
                    }
                    last_err = format!("{} network error: {}", answer_spec.id, format_error_chain(&e));
                    continue;
                }
            };

            let status = resp.status();
            if status.as_u16() == 429 {
                let text = resp.text().await.unwrap_or_default();
                last_err = format!("{} rate-limited (429): {text}", answer_spec.id);
                continue;
            }
            if !status.is_success() {
                let text = resp.text().await.unwrap_or_default();
                yield Ok(Event::default().data(
                    serde_json::to_string(&StreamEvent::Error {
                        message: format!("{} error {}: {}", answer_spec.id, status.as_u16(), extract_groq_error(&text)),
                    }).unwrap()
                ));
                return;
            }

            // Stream answer
            let (content, prompt_tokens, completion_tokens, total_tokens) = if answer_spec.stream {
                let mut content = String::new();
                let mut prompt_tokens = 0;
                let mut completion_tokens = 0;
                let mut total_tokens = 0;
                let mut updates = stream_provider_response(
                    resp,
                    answer_spec.id.to_string(),
                    payload.model.clone(),
                );
                while let Some(update) = updates.recv().await {
                    match update {
                        Ok(ProviderStreamUpdate::Delta(delta)) => {
                            content.push_str(&delta);
                            yield Ok(Event::default().data(
                                serde_json::to_string(&StreamEvent::Delta { content: delta }).unwrap()
                            ));
                        }
                        Ok(ProviderStreamUpdate::Usage {
                            prompt_tokens: prompt,
                            completion_tokens: completion,
                            total_tokens: total,
                        }) => {
                            prompt_tokens = prompt;
                            completion_tokens = completion;
                            total_tokens = total;
                        }
                        Err(e) => {
                            yield Ok(Event::default().data(
                                serde_json::to_string(&StreamEvent::Error {
                                    message: format!("Answer stream error: {}", e.1),
                                }).unwrap()
                            ));
                            return;
                        }
                    }
                }
                (content, prompt_tokens, completion_tokens, total_tokens)
            } else {
                let text = match resp.text().await {
                    Ok(t) => t,
                    Err(e) => {
                        yield Ok(Event::default().data(
                            serde_json::to_string(&StreamEvent::Error {
                                message: format!("Answer response error: {}", e),
                            }).unwrap()
                        ));
                        continue;
                    }
                };
                match parse_json_chat_response(&text, answer_spec.id, &payload.model) {
                    Ok(c) => c,
                    Err(e) => {
                        yield Ok(Event::default().data(
                            serde_json::to_string(&StreamEvent::Error {
                                message: format!("Answer parse error: {}", e.1),
                            }).unwrap()
                        ));
                        continue;
                    }
                }
            };

            if !answer_spec.stream {
                for chunk in content.chars().collect::<Vec<_>>().chunks(3) {
                    let s: String = chunk.iter().collect();
                    yield Ok(Event::default().data(
                        serde_json::to_string(&StreamEvent::Delta { content: s }).unwrap()
                    ));
                }
            }

            // Log usage
            if let Some(db) = &state.db {
                let logs: Collection<UsageLogDoc> = db.collection("usage_logs");
                let _ = logs
                    .insert_one(UsageLogDoc {
                        user_email: auth.email.clone(),
                        model: payload.model.clone(),
                        provider: answer_spec.id.to_string(),
                        prompt_tokens,
                        completion_tokens,
                        total_tokens,
                        created_at: BsonDateTime::now(),
                    })
                    .await;
            }

            yield Ok(Event::default().data(
                serde_json::to_string(&StreamEvent::Done {
                    usage: Some(UsageInfo {
                        prompt_tokens,
                        completion_tokens,
                        total_tokens,
                    }),
                }).unwrap()
            ));
            return;
        }

        yield Ok(Event::default().data(
            serde_json::to_string(&StreamEvent::Error {
                message: last_err,
            }).unwrap()
        ));
    };

    Ok(Sse::new(stream).into_response())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn custom_prompt_receives_active_task_context_and_duplicate_rule() {
        let tasks = vec![
            json!({"title":"Read 10 pages","remindAt":"2026-12-04T09:00:00","repeat":"daily"}),
            json!({"title":"Finished task","done":true}),
        ];
        let prompt = build_system_prompt(
            "Memory: REPLACE_MEMORY\nNow: REPLACE_CURRENT_DATETIME\nREPLACE_EXISTING_TASKS",
            "- Prefers mornings",
            "2026-12-03T20:00:00",
            &tasks,
        );

        assert!(prompt.contains("Prefers mornings"));
        assert!(prompt.contains("2026-12-03T20:00:00"));
        assert!(prompt.contains("Read 10 pages"));
        assert!(prompt.contains("Finished task"));
        assert!(prompt.contains("MILOS APP CAPABILITIES"));

        let appended = build_system_prompt("Custom instructions", "", "unknown", &tasks);
        assert!(appended.starts_with("Custom instructions\n\nEXISTING TASKS"));
    }

    #[test]
    fn thinking_and_answer_receive_context_without_chain_of_thought() {
        let conversation = vec![
            json!({"role":"user","content":"First question"}),
            json!({"role":"assistant","content":"First answer"}),
            json!({"role":"user","content":"Current request"}),
        ];
        let thinking = build_thinking_messages("App context", &conversation);
        assert_eq!(thinking.len(), 4);
        assert!(thinking[0]["content"]
            .as_str()
            .unwrap()
            .contains("thinking phase"));
        assert_eq!(thinking[1], conversation[0]);
        assert_eq!(thinking[3], conversation[2]);

        let answer = answer_messages_with_summary("App context", &conversation, "Relevant summary");
        assert_eq!(answer.len(), 5);
        assert_eq!(answer[1], conversation[0]);
        assert_eq!(answer[3], conversation[2]);
        assert!(answer[4]["content"]
            .as_str()
            .unwrap()
            .contains("Relevant summary"));
    }

    #[test]
    fn report_schedule_and_content_cover_the_whole_day() {
        assert!(daily_report_due(true, 20 * 60, 20 * 60));
        assert!(!daily_report_due(true, 20 * 60, 19 * 60));
        assert!(!daily_report_due(false, 20 * 60, 22 * 60));
        let backup = BackupDoc {
            user_id: "user".into(),
            tasks: vec![
                json!({"title":"Done","remindAt":"2026-12-04T09:00:00","done":true}),
                json!({"title":"Failed","remindAt":"2026-12-04T10:00:00","failed":true}),
                json!({"title":"Missed","remindAt":"2026-12-04T11:00:00"}),
                json!({"title":"Later","remindAt":"2026-12-04T23:00:00"}),
            ],
            progress: json!({
                "customHabits":[{"history":{"2026-12-04":true}},{"history":{}}],
                "prayersByDay":{"2026-12-04":{"Fajr":1,"Dhuhr":0,"Asr":1}},
                "streakCount":4,
                "customStreaks":[{"lastResetDate":"2026-12-04T08:00:00"}]
            }),
            deleted_tasks: HashMap::new(),
            updated_at: None,
        };
        let report = build_daily_report(&backup, "2026-12-04", 20 * 60);
        assert!(report.contains("Completed tasks (1): Done"));
        assert!(report.contains("Failed tasks (1): Failed"));
        assert!(report.contains("Missed (1): Missed"));
        assert!(!report.contains("Missed (2)"));
        assert!(report.contains("Daily habits: 1/2"));
        assert!(report.contains("Prayers recorded: 2"));
        assert!(report.contains("Streak resets: 1"));
    }
}

// ─── MCP (Model Context Protocol) endpoint ────────────────────────────────────
// Streamable-HTTP MCP server on POST /api/mcp: clients send JSON-RPC messages
// and receive JSON responses. This server does not offer a server-initiated
// SSE stream; GET returns 405, which the spec allows (clients then stay
// POST-only). Auth is the same Bearer JWT as the rest of the API.

use time::format_description::well_known::Rfc3339;
use time::{Duration, OffsetDateTime};

const MCP_VERSION: &str = "2025-06-18";

fn mcp_now() -> String {
    let raw = OffsetDateTime::now_utc()
        .format(&Rfc3339)
        .unwrap_or_default();
    // Normalize UTC offsets to the app's Dart `toUtc().toIso8601String()` shape.
    if let Some(stripped) = raw.strip_suffix("+00:00") {
        format!("{stripped}Z")
    } else {
        raw
    }
}

fn mcp_parse_ts(s: &str) -> Option<OffsetDateTime> {
    if let Ok(t) = OffsetDateTime::parse(s, &Rfc3339) {
        return Some(t);
    }
    // Common shapes models send: "YYYY-MM-DD HH:MM[:SS]", "YYYY-MM-DDTHH:MM",
    // or a seconds-precision stamp with no offset (treated as UTC).
    let clean = s.trim().replace(' ', "T");
    if let Ok(t) = OffsetDateTime::parse(&clean, &Rfc3339) {
        return Some(t);
    }
    if clean.len() == 16 {
        // no seconds and no offset yet -> seconds precision, UTC
        return OffsetDateTime::parse(&format!("{clean}:00Z"), &Rfc3339).ok();
    }
    if clean.len() == 19 {
        return OffsetDateTime::parse(&format!("{clean}Z"), &Rfc3339).ok();
    }
    None
}

/// First10 chars of an RFC3339 timestamp = "YYYY-MM-DD" (UTC as stored).
fn mcp_day_key(ts: &str) -> String {
    ts.chars().take(10).collect()
}

fn mcp_today_key() -> String {
    mcp_day_key(&mcp_now())
}

fn rpc_ok(id: Value, result: Value) -> Value {
    json!({ "jsonrpc": "2.0", "id": id, "result": result })
}

fn rpc_err(id: Value, code: i64, message: impl std::fmt::Display) -> Value {
    json!({
        "jsonrpc": "2.0",
        "id": id,
        "error": { "code": code, "message": message.to_string() }
    })
}

/// GET probe: we are POST-only (no server-initiated SSE stream).
async fn mcp_probe() -> StatusCode {
    StatusCode::METHOD_NOT_ALLOWED
}

async fn mcp_endpoint(
    State(state): State<AppState>,
    auth: McpAuth,
    Json(payload): Json<Value>,
) -> Response {
    let auth = AuthUser {
        user_id: auth.user_id,
        email: auth.email,
    };
    match payload {
        Value::Array(items) => {
            let mut out = Vec::new();
            for item in items {
                if let Some(resp) = mcp_process(&state, &auth, item).await {
                    out.push(resp);
                }
            }
            if out.is_empty() {
                StatusCode::ACCEPTED.into_response()
            } else {
                Json(Value::Array(out)).into_response()
            }
        }
        other => match mcp_process(&state, &auth, other).await {
            Some(resp) => Json(resp).into_response(),
            None => StatusCode::ACCEPTED.into_response(),
        },
    }
}

async fn mcp_process(state: &AppState, auth: &AuthUser, msg: Value) -> Option<Value> {
    let obj = match msg.as_object() {
        Some(o) => o,
        None => return Some(rpc_err(Value::Null, -32600, "Invalid Request")),
    };
    // No id → notification: accepted, no reply.
    let id = obj.get("id")?.clone();
    let method = obj.get("method").and_then(|m| m.as_str()).unwrap_or("");
    let params = obj.get("params").cloned().unwrap_or_else(|| json!({}));

    match method {
        "initialize" => {
            let client_ver = params
                .get("protocolVersion")
                .and_then(|v| v.as_str())
                .unwrap_or(MCP_VERSION);
            Some(rpc_ok(
                id,
                json!({
                    "protocolVersion": client_ver,
                    "capabilities": {
                 "tools": { "listChanged": false },
          "resources": { "subscribe": false, "listChanged": false }
             },
                    "serverInfo": {
                        "name": "milos",
                        "version": env!("CARGO_PKG_VERSION")
                    },
                    "instructions": "MILOS personal task & skill manager. Start with milos_today. \
                        Tasks and skills share one id space (skills are tasks with category=learning). \
                        Timestamps are UTC; dates use YYYY-MM-DD. Importance: normal | important | high. \
                        Read the resource milos://guide (MILOS MCP guide) for what each tool does and how to use it."
                }),
            ))
        }
        "ping" => Some(rpc_ok(id, json!({}))),
        "tools/list" => Some(rpc_ok(id, json!({ "tools": mcp_tools() }))),
        "resources/list" => Some(rpc_ok(id, json!({ "resources": mcp_resources() }))),
        "resources/read" => {
            let uri = params.get("uri").and_then(|v| v.as_str()).unwrap_or("");
            match mcp_resource_text(uri) {
                Some(text) => Some(rpc_ok(
             id,
             json!({ "contents": [{ "uri": uri, "mimeType": MCP_GUIDE_MIME, "text": text }] }),
                )),
                None => Some(rpc_err(id, -32002, format!("Resource not found: {uri}"))),
            }
        }
        "tools/call" => {
            let name = params
                .get("name")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_string();
            let args = mcp_normalize_args(
                &params
                    .get("arguments")
                    .cloned()
                    .unwrap_or_else(|| json!({})),
            );
            if !mcp_tool_names().contains(&name.as_str()) {
                return Some(rpc_err(id, -32602, format!("Unknown tool: {name}")));
            }
            match mcp_call(state, auth, &name, &args).await {
                Ok(text) => Some(rpc_ok(
                    id,
                    json!({
                        "content": [{ "type": "text", "text": text }],
                        "isError": false
                    }),
                )),
                Err(message) => Some(rpc_ok(
                    id,
                    json!({
                        "content": [{ "type": "text", "text": message }],
                        "isError": true
                    }),
                )),
            }
        }
        other => Some(rpc_err(id, -32601, format!("Method not found: {other}"))),
    }
}

// ─── MCP data helpers ─────────────────────────────────────────────────────────

async fn mcp_load(state: &AppState, user_id: &str) -> Result<BackupDoc, String> {
    let db = require_db(state).map_err(|e| e.1)?;
    let backups: Collection<BackupDoc> = db.collection("user_backups");
    match backups
        .find_one(doc! { "_id": user_id })
        .await
        .map_err(|e| format!("Database error: {e}"))?
    {
        Some(backup) => Ok(backup),
        None => Ok(BackupDoc {
            user_id: user_id.to_string(),
            tasks: Vec::new(),
            progress: json!({}),
            deleted_tasks: HashMap::new(),
            updated_at: None,
        }),
    }
}

async fn mcp_save(state: &AppState, backup: &BackupDoc) -> Result<(), String> {
    let db = require_db(state).map_err(|e| e.1)?;
    let backups: Collection<BackupDoc> = db.collection("user_backups");
    let tasks_bson =
        mongodb::bson::to_bson(&backup.tasks).map_err(|e| format!("Encode error: {e}"))?;
    let deletions_bson = mongodb::bson::to_bson(&backup.deleted_tasks)
        .map_err(|e| format!("Encode error: {e}"))?;
    backups
        .update_one(
            doc! { "_id": &backup.user_id },
            doc! {
                "$set": {
                    "tasks": tasks_bson,
                    "deleted_tasks": deletions_bson,
                    "updated_at": BsonDateTime::now(),
                }
            },
        )
        .upsert(true)
        .await
        .map_err(|e| format!("Database error: {e}"))?;
    Ok(())
}

/// Numeric view of a task's id: JSON number (int or float) or numeric string.
fn task_numeric_id(task: &Value) -> Option<i64> {
    match task.get("id")? {
        Value::Number(n) => n.as_i64().or_else(|| n.as_f64().map(|f| f as i64)),
        Value::String(s) => s.trim().parse::<i64>().ok(),
        _ => None,
    }
}

/// Mirrors the app's `reconcileTasks`: a task is hidden when a tombstone exists
/// whose deletion time is not before the task's updatedAt. Stale tombstones
/// (task re-created after deletion, so its id was recycled) do NOT hide it —
/// reads and writes must agree, otherwise a visible task rejects updates.
fn mcp_task_hidden(backup: &BackupDoc, task: &Value) -> bool {
    let id = match task_numeric_id(task) {
        Some(i) => i,
        None => return false,
    };
    let deleted_at = match backup.deleted_tasks.get(&id.to_string()) {
        Some(s) => s.clone(),
        None => return false,
    };
    let del = match mcp_parse_ts(&deleted_at) {
        Some(d) => d,
        None => return false, // unparseable tombstone → keep (app treats as null)
    };
    match task
        .get("updatedAt")
        .and_then(|v| v.as_str())
        .and_then(|s| mcp_parse_ts(s))
    {
        None => true, // tombstoned and no valid updatedAt → drop
        Some(updated) => updated <= del,
    }
}

fn mcp_visible(backup: &BackupDoc) -> Vec<Value> {
    backup
        .tasks
        .iter()
        .filter(|task| !mcp_task_hidden(backup, task))
        .cloned()
        .collect()
}

/// Actionable "not found": tell the model which ids do exist.
fn mcp_task_missing(backup: &BackupDoc, id: i64) -> String {
    let mut ids: Vec<i64> = backup.tasks.iter().filter_map(task_numeric_id).collect();
    ids.sort_unstable();
    ids.dedup();
    ids.truncate(12);
    if ids.is_empty() {
        format!("task {id} not found - there are no tasks.")
    } else {
        format!(
            "task {id} not found. Ids in your list include {ids:?}. \
             Call milos_list_tasks with status=all to get the right id."
        )
    }
}

/// Tool arguments sometimes arrive using the camelCase names the task JSON
/// shows (models echo what they read). Map them onto the snake_case names the
/// handlers expect. Canonical keys win when both forms are present.
fn mcp_normalize_args(args: &Value) -> Value {
    const ALIASES: &[(&str, &str)] = &[
        ("taskId", "id"),
        ("task_id", "id"),
        ("remindAt", "remind_at"),
        ("remindUntil", "remind_until"),
        ("inProgress", "in_progress"),
        ("scheduleMode", "schedule_mode"),
        ("customRepeatEvery", "custom_repeat_every"),
        ("customRepeatUnit", "custom_repeat_unit"),
        ("superReminderIntervalMinutes", "super_reminder_interval_minutes"),
        ("completedSteps", "completed_steps"),
        ("skillSteps", "skill_steps"),
        ("skillProgress", "skill_progress"),
        ("finishNudge", "finish_nudge"),
    ];
    let obj = match args.as_object() {
        Some(o) => o,
        None => return args.clone(),
    };
    let mut out = serde_json::Map::new();
    for (k, v) in obj {
        let mut canon: Option<&str> = None;
        for pair in ALIASES.iter() {
            let (alias, target) = *pair;
            if alias == k.as_str() {
                canon = Some(target);
            }
        }
        if let Some(target) = canon {
            out.insert(target.to_string(), v.clone());
        }
    }
    for (k, v) in obj {
        let is_alias = ALIASES.iter().any(|pair| pair.0 == k.as_str());
        if !is_alias {
            out.insert(k.clone(), v.clone());
        }
    }
    Value::Object(out)
}

fn mcp_arg_str<'a>(args: &'a Value, key: &str) -> Option<&'a str> {
    args.get(key).and_then(|v| v.as_str())
}

fn mcp_arg_i64(args: &Value, key: &str) -> Option<i64> {
    match args.get(key)? {
        Value::Number(n) => n.as_i64().or_else(|| n.as_f64().map(|f| f as i64)),
        // Models sometimes quote numbers ("12").
        Value::String(s) => s.trim().parse::<i64>().ok(),
        _ => None,
    }
}

fn mcp_arg_bool(args: &Value, key: &str) -> Option<bool> {
    args.get(key).and_then(|v| v.as_bool())
}

fn mcp_limit(args: &Value, default: i64) -> usize {
    mcp_arg_i64(args, "limit")
        .unwrap_or(default)
        .clamp(1, 200) as usize
}

fn mcp_importance(raw: Option<&str>) -> Result<String, String> {
    match raw.map(|s| s.trim().to_ascii_lowercase()).as_deref() {
        None | Some("normal") => Ok("normal".into()),
        Some("important") | Some("necessary") => Ok("necessary".into()),
        Some("high") | Some("supernecessary") | Some("super necessary")
        | Some("super_necessary") => Ok("superNecessary".into()),
        Some(other) => Err(format!(
            "invalid importance '{other}' — use normal | important | high"
        )),
    }
}

fn mcp_repeat(raw: Option<&str>) -> Result<String, String> {
    match raw.map(|s| s.trim().to_ascii_lowercase()).as_deref() {
        None => Ok("none".into()),
        Some(v @ ("none" | "daily" | "weekly" | "monthly" | "custom")) => Ok(v.into()),
        Some(other) => Err(format!(
            "invalid repeat '{other}' — use none | daily | weekly | monthly | custom"
        )),
    }
}

fn mcp_category(raw: Option<&str>) -> Result<String, String> {
    match raw.map(|s| s.trim().to_ascii_lowercase()).as_deref() {
        None => Ok("regular".into()),
        Some("regular") => Ok("regular".into()),
        Some("learning") | Some("skill") => Ok("learning".into()),
        Some(other) => Err(format!(
            "invalid category '{other}' — use regular | learning"
        )),
    }
}

fn mcp_skill_steps(raw: &Value) -> Result<Vec<Value>, String> {
    let arr = raw
        .as_array()
        .ok_or_else(|| "skill_steps must be an array".to_string())?;
    let mut out = Vec::new();
    for item in arr {
        let title = item
            .get("title")
            .and_then(|v| v.as_str())
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .ok_or_else(|| "each skill step needs a non-empty title".to_string())?
            .to_string();
        let date = item
            .get("date")
            .and_then(|v| v.as_str())
            .map(str::to_string)
            .unwrap_or_else(mcp_now);
        let done = item
            .get("done")
            .and_then(|v| v.as_bool())
            .unwrap_or(false);
        out.push(json!({ "title": title, "date": date, "done": done }));
    }
    if out.len() > 200 {
        return Err("skill_steps limited to 200 entries".into());
    }
    Ok(out)
}

/// Progress percent mirroring the app: round(done / total * 100),0 when empty.
fn mcp_skill_percent(steps: &[Value]) -> i64 {
    if steps.is_empty() {
        return 0;
    }
    let done = steps
        .iter()
        .filter(|s| s.get("done").and_then(|v| v.as_bool()).unwrap_or(false))
        .count();
    ((done as f64 / steps.len() as f64) * 100.0).round() as i64
}

fn mcp_next_id(tasks: &[Value]) -> i64 {
    tasks
        .iter()
        .filter_map(task_numeric_id)
        .max()
        .unwrap_or(0)
        + 1
}

fn mcp_rewind_at(day: &str) -> bool {
    // day key < today key (both "YYYY-MM-DD", lexicographic = chronological)
    day < mcp_today_key().as_str()
}

/// Shared list filter for tasks / archive / skills.
fn mcp_apply_filters(
    tasks: Vec<Value>,
    status: &str,
    day: Option<&str>,
    category: Option<&str>,
) -> Vec<Value> {
    tasks
        .into_iter()
        .filter(|t| {
            let done = t.get("done").and_then(|v| v.as_bool()).unwrap_or(false);
            let failed = t
                .get("failed")
                .and_then(|v| v.as_bool())
                .unwrap_or(false);
            let ok_status = match status {
                "all" => true,
                "pending" => !done && !failed,
                "done" => done,
                "failed" => failed,
                "overdue" => {
                    if done || failed {
                        false
                    } else {
                        t.get("remindAt")
                            .and_then(|v| v.as_str())
                            .map(mcp_day_key)
                            .map(|d| mcp_rewind_at(&d))
                            .unwrap_or(false)
                    }
                }
                _ => true,
            };
            if !ok_status {
                return false;
            }
            if let Some(d) = day {
                let task_day = t.get("remindAt").and_then(|v| v.as_str()).map(mcp_day_key);
                if task_day.as_deref() != Some(d) {
                    return false;
                }
            }
            if let Some(c) = category {
                let task_cat = t
                    .get("category")
                    .and_then(|v| v.as_str())
                    .unwrap_or("regular");
                if task_cat != c {
                    return false;
                }
            }
            true
        })
        .collect()
}

fn mcp_sort_by_remind(tasks: &mut [Value], descending: bool) {
    tasks.sort_by(|a, b| {
        let ka = a.get("remindAt").and_then(|v| v.as_str()).unwrap_or("");
        let kb = b.get("remindAt").and_then(|v| v.as_str()).unwrap_or("");
        if descending {
            kb.cmp(ka)
        } else {
            ka.cmp(kb)
        }
    });
}

fn mcp_day_counts(tasks: &[Value], day: &str) -> Value {
    let mut pending = 0;
    let mut done = 0;
    let mut failed = 0;
    for t in tasks {
        let t_day = t.get("remindAt").and_then(|v| v.as_str()).map(mcp_day_key);
        if t_day.as_deref() != Some(day) {
            continue;
        }
        let is_done = t.get("done").and_then(|v| v.as_bool()).unwrap_or(false);
        let is_failed = t
            .get("failed")
            .and_then(|v| v.as_bool())
            .unwrap_or(false);
        if is_done {
            done += 1;
        } else if is_failed {
            failed += 1;
        } else {
            pending += 1;
        }
    }
    json!({ "pending": pending, "done": done, "failed": failed })
}

// ─── MCP tool implementations ─────────────────────────────────────────────────

async fn mcp_call(
    state: &AppState,
    auth: &AuthUser,
    name: &str,
    args: &Value,
) -> Result<String, String> {
    match name {
        "milos_today" => mcp_today(state, auth, args).await,
        "milos_list_tasks" => mcp_list_tasks(state, auth, args).await,
        "milos_list_archive" => mcp_list_archive(state, auth, args).await,
        "milos_list_skills" => mcp_list_skills(state, auth, args).await,
        "milos_get_progress" => mcp_get_progress(state, auth).await,
        "milos_create_task" => mcp_create_task(state, auth, args).await,
        "milos_update_task" => mcp_update_task(state, auth, args).await,
        "milos_complete_task" => mcp_complete_task(state, auth, args).await,
        "milos_delete_task" => mcp_delete_task(state, auth, args).await,
        "milos_get_daily_report" => mcp_get_daily_report(state, auth, args).await,
        "milos_get_task" => mcp_get_task(state, auth, args).await,
        "milos_search" => mcp_search(state, auth, args).await,
        "milos_stats" => mcp_stats(state, auth, args).await,
        "milos_reschedule_overdue" => mcp_reschedule_overdue(state, auth, args).await,
        "milos_bulk_complete" => mcp_bulk_complete(state, auth, args).await,
        other => Err(format!("Unknown tool: {other}")),
    }
}

async fn mcp_today(state: &AppState, auth: &AuthUser, args: &Value) -> Result<String, String> {
    let backup = mcp_load(state, &auth.user_id).await?;
    let visible = mcp_visible(&backup);
    let day = mcp_arg_str(args, "date")
        .map(str::to_string)
        .unwrap_or_else(mcp_today_key);
    let mut pending: Vec<Value> = mcp_apply_filters(visible.clone(), "pending", Some(&day), None);
    mcp_sort_by_remind(&mut pending, false);
    let counts = mcp_day_counts(&visible, &day);
    Ok(json!({
        "date": day,
        "counts": counts,
        "tasks": pending,
    })
    .to_string())
}

async fn mcp_list_tasks(
    state: &AppState,
    auth: &AuthUser,
    args: &Value,
) -> Result<String, String> {
    let backup = mcp_load(state, &auth.user_id).await?;
    let status = mcp_arg_str(args, "status").unwrap_or("pending");
    if !matches!(
        status,
        "pending" | "done" | "failed" | "overdue" | "all"
    ) {
        return Err(format!(
            "invalid status '{status}' — use pending | done | failed | overdue | all"
        ));
    }
    let category = match mcp_arg_str(args, "category") {
        Some(c) => Some(mcp_category(Some(c))?),
        None => None,
    };
    let day = mcp_arg_str(args, "date");
    let mut list = mcp_apply_filters(mcp_visible(&backup), status, day, category.as_deref());
    mcp_sort_by_remind(&mut list, false);
    list.truncate(mcp_limit(args, 50));
    Ok(json!({ "count": list.len(), "tasks": list }).to_string())
}

async fn mcp_list_archive(
    state: &AppState,
    auth: &AuthUser,
    args: &Value,
) -> Result<String, String> {
    let backup = mcp_load(state, &auth.user_id).await?;
    let include = mcp_arg_str(args, "include").unwrap_or("all");
    let status = match include {
        "all" | "done" | "failed" => include,
        other => {
            return Err(format!(
                "invalid include '{other}' — use all | done | failed"
            ))
        }
    };
    let day = mcp_arg_str(args, "date");
    // The app archive shows done + failed tasks; "done"/"failed" narrow it.
    let filter_status = if status == "all" { "all" } else { status };
    let mut list: Vec<Value> = mcp_apply_filters(mcp_visible(&backup), filter_status, day, None)
        .into_iter()
        .filter(|t| {
            let done = t.get("done").and_then(|v| v.as_bool()).unwrap_or(false);
            let failed = t
                .get("failed")
                .and_then(|v| v.as_bool())
                .unwrap_or(false);
            if status == "all" {
                done || failed
            } else {
                true // status already filtered
            }
        })
        .collect();
    mcp_sort_by_remind(&mut list, true);
    list.truncate(mcp_limit(args, 50));
    Ok(json!({ "count": list.len(), "tasks": list }).to_string())
}

async fn mcp_list_skills(
    state: &AppState,
    auth: &AuthUser,
    args: &Value,
) -> Result<String, String> {
    let backup = mcp_load(state, &auth.user_id).await?;
    let include_done = mcp_arg_bool(args, "include_done").unwrap_or(true);
    let mut list: Vec<Value> = mcp_apply_filters(
        mcp_visible(&backup),
        if include_done { "all" } else { "pending" },
        None,
        Some("learning"),
    );
    mcp_sort_by_remind(&mut list, false);
    list.truncate(mcp_limit(args, 50));
    Ok(json!({ "count": list.len(), "skills": list }).to_string())
}

async fn mcp_get_progress(state: &AppState, auth: &AuthUser) -> Result<String, String> {
    let backup = mcp_load(state, &auth.user_id).await?;
    Ok(json!({ "progress": backup.progress }).to_string())
}

async fn mcp_create_task(
    state: &AppState,
    auth: &AuthUser,
    args: &Value,
) -> Result<String, String> {
    let title = mcp_arg_str(args, "title")
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .ok_or_else(|| "title is required (1-500 characters)".to_string())?
        .to_string();
    if title.chars().count() > 500 {
        return Err("title limited to 500 characters".into());
    }

    let remind_at = match mcp_arg_str(args, "remind_at") {
        Some(raw) => {
            if mcp_parse_ts(raw).is_none() {
                return Err(format!(
                    "remind_at must be an RFC3339 timestamp, got '{raw}'"
                ));
            }
            raw.to_string()
        }
        None => mcp_now(),
    };
    let remind_until = match mcp_arg_str(args, "remind_until") {
        Some(raw) => {
            if mcp_parse_ts(raw).is_none() {
                return Err(format!(
                    "remind_until must be an RFC3339 timestamp, got '{raw}'"
                ));
            }
            raw.to_string()
        }
        None => {
            let base = mcp_parse_ts(&remind_at).unwrap_or_else(|| OffsetDateTime::now_utc());
            (base + Duration::hours(1))
                .format(&Rfc3339)
                .unwrap_or_else(|_| remind_at.clone())
        }
    };

    let importance = mcp_importance(mcp_arg_str(args, "importance"))?;
    let repeat = mcp_repeat(mcp_arg_str(args, "repeat"))?;
    let category = mcp_category(mcp_arg_str(args, "category"))?;
    if let Some(raw) = mcp_arg_str(args, "custom_repeat_unit") {
        if !matches!(raw, "days" | "weeks" | "months") {
            return Err("custom_repeat_unit must be days | weeks | months".into());
        }
    }
    let skill_progress = mcp_arg_i64(args, "skill_progress").unwrap_or(0);
    if !(0..=100).contains(&skill_progress) {
        return Err("skill_progress must be between 0 and 100".into());
    }

    let mut backup = mcp_load(state, &auth.user_id).await?;
    let next_id = mcp_next_id(&backup.tasks);

    let mut task = json!({
        "id": next_id,
        "title": title,
        "remindAt": remind_at,
        "remindUntil": remind_until,
        "done": false,
        "importance": importance,
        "superReminderIntervalMinutes": 15,
        "scheduleMode": "range",
        "repeat": repeat,
        "customRepeatEvery": mcp_arg_i64(args, "custom_repeat_every").unwrap_or(1),
        "customRepeatUnit": mcp_arg_str(args, "custom_repeat_unit").unwrap_or("days"),
        "updatedAt": mcp_now(),
    });

    if let Some(steps) = args.get("steps") {
        let arr = steps
            .as_array()
            .ok_or_else(|| "steps must be an array of strings".to_string())?;
        let mut out = Vec::new();
        for s in arr {
            let text = s
                .as_str()
                .ok_or_else(|| "steps must be an array of strings".to_string())?;
            out.push(text.to_string());
        }
        if !out.is_empty() {
            task["steps"] = json!(out);
        }
    }
    if let Some(raw) = args.get("skill_steps") {
        let steps = mcp_skill_steps(raw)?;
        if !steps.is_empty() {
            let percent = mcp_skill_percent(&steps);
            task["skillSteps"] = json!(steps);
            if args.get("skill_progress").is_none() {
                task["skillProgress"] = json!(percent);
            }
        }
    }
    if skill_progress > 0 && task.get("skillProgress").is_none() {
        task["skillProgress"] = json!(skill_progress);
    }
    if category == "learning" {
        task["category"] = json!("learning");
    }
    if mcp_arg_bool(args, "in_progress").unwrap_or(false) {
        task["inProgress"] = json!(true);
    }
    if let Some(n) = mcp_arg_str(args, "nudge").filter(|s| !s.is_empty()) {
        task["nudge"] = json!(n);
    }
    if let Some(n) = mcp_arg_str(args, "finish_nudge").filter(|s| !s.is_empty()) {
        task["finishNudge"] = json!(n);
    }

    backup.tasks.push(task.clone());
    mcp_save(state, &backup).await?;
    Ok(json!({ "created": task }).to_string())
}

async fn mcp_update_task(
    state: &AppState,
    auth: &AuthUser,
    args: &Value,
) -> Result<String, String> {
    let id = mcp_arg_i64(args, "id").ok_or_else(|| "id is required".to_string())?;
    let mut backup = mcp_load(state, &auth.user_id).await?;

    let idx = backup
        .tasks
        .iter()
        .position(|t| task_numeric_id(t) == Some(id))
        .ok_or_else(|| mcp_task_missing(&backup, id))?;
    if mcp_task_hidden(&backup, &backup.tasks[idx]) {
        return Err(format!("task {id} was deleted"));
    }
    let task = backup.tasks[idx]
        .as_object_mut()
        .ok_or_else(|| "stored task is malformed".to_string())?;

    let mut changed = false;

    if let Some(raw) = mcp_arg_str(args, "title") {
        let title = raw.trim();
        if title.is_empty() || title.chars().count() > 500 {
            return Err("title must be 1-500 characters".into());
        }
        task.insert("title".into(), json!(title));
        changed = true;
    }
    for (key, field) in [
        ("remind_at", "remindAt"),
        ("remind_until", "remindUntil"),
    ] {
        if let Some(raw) = mcp_arg_str(args, key) {
            if mcp_parse_ts(raw).is_none() {
                return Err(format!("{key} must be an RFC3339 timestamp, got '{raw}'"));
            }
            task.insert(field.into(), json!(raw));
            changed = true;
        }
    }
    if let Some(raw) = mcp_arg_str(args, "importance") {
        task.insert("importance".into(), json!(mcp_importance(Some(raw))?));
        changed = true;
    }
    if let Some(raw) = mcp_arg_str(args, "repeat") {
        task.insert("repeat".into(), json!(mcp_repeat(Some(raw))?));
        changed = true;
    }
    if let Some(raw) = mcp_arg_str(args, "category") {
        task.insert("category".into(), json!(mcp_category(Some(raw))?));
        changed = true;
    }
    if let Some(raw) = mcp_arg_str(args, "schedule_mode") {
        if !matches!(raw, "range" | "fixed") {
            return Err("schedule_mode must be range | fixed".into());
        }
        task.insert("scheduleMode".into(), json!(raw));
        changed = true;
    }
    if let Some(raw) = mcp_arg_str(args, "custom_repeat_unit") {
        if !matches!(raw, "days" | "weeks" | "months") {
            return Err("custom_repeat_unit must be days | weeks | months".into());
        }
        task.insert("customRepeatUnit".into(), json!(raw));
        changed = true;
    }
    if let Some(n) = mcp_arg_i64(args, "custom_repeat_every") {
        if n < 1 || n > 999 {
            return Err("custom_repeat_every must be between 1 and 999".into());
        }
        task.insert("customRepeatEvery".into(), json!(n));
        changed = true;
    }
    if let Some(n) = mcp_arg_i64(args, "super_reminder_interval_minutes") {
        if n < 1 || n > 1440 {
            return Err("super_reminder_interval_minutes must be 1-1440".into());
        }
        task.insert("superReminderIntervalMinutes".into(), json!(n));
        changed = true;
    }
    if let Some(v) = mcp_arg_bool(args, "done") {
        task.insert("done".into(), json!(v));
        if v {
            task.insert("failed".into(), json!(false));
            task.insert("inProgress".into(), json!(false));
        }
        changed = true;
    }
    if let Some(v) = mcp_arg_bool(args, "failed") {
        task.insert("failed".into(), json!(v));
        if v {
            task.insert("done".into(), json!(false));
        }
        changed = true;
    }
    if let Some(v) = mcp_arg_bool(args, "in_progress") {
        task.insert("inProgress".into(), json!(v));
        changed = true;
    }
    if let Some(raw) = args.get("steps") {
        let arr = raw
            .as_array()
            .ok_or_else(|| "steps must be an array of strings".to_string())?;
        let mut out = Vec::new();
        for s in arr {
            let text = s
                .as_str()
                .ok_or_else(|| "steps must be an array of strings".to_string())?;
            out.push(text.to_string());
        }
        task.insert("steps".into(), json!(out));
        changed = true;
    }
    if let Some(raw) = args.get("completed_steps") {
        let arr = raw
            .as_array()
            .ok_or_else(|| "completed_steps must be an array of integers".to_string())?;
        let mut out = Vec::new();
        for s in arr {
            let n = s
                .as_i64()
                .ok_or_else(|| "completed_steps must be an array of integers".to_string())?;
            if n < 0 || n > 10000 {
                return Err("completed_steps entries must be 0-10000".into());
            }
            out.push(n);
        }
        task.insert("completedSteps".into(), json!(out));
        changed = true;
    }
    if let Some(raw) = args.get("skill_steps") {
        let steps = mcp_skill_steps(raw)?;
        let percent = mcp_skill_percent(&steps);
        task.insert("skillSteps".into(), json!(steps));
        if args.get("skill_progress").is_none() {
            task.insert("skillProgress".into(), json!(percent));
        }
        changed = true;
    }
    if let Some(n) = mcp_arg_i64(args, "skill_progress") {
        if !(0..=100).contains(&n) {
            return Err("skill_progress must be between 0 and 100".into());
        }
        task.insert("skillProgress".into(), json!(n));
        changed = true;
    }
    if let Some(n) = mcp_arg_str(args, "nudge") {
        task.insert("nudge".into(), json!(n));
        changed = true;
    }
    if let Some(n) = mcp_arg_str(args, "finish_nudge") {
        task.insert("finishNudge".into(), json!(n));
        changed = true;
    }

    if !changed {
        return Err(
            "no updatable fields provided - accepted fields: title, remind_at, remind_until, \
             importance, repeat, category, schedule_mode, custom_repeat_every, \
             custom_repeat_unit, super_reminder_interval_minutes, done, failed, in_progress, \
             steps, completed_steps, skill_steps, skill_progress, nudge, finish_nudge"
                .into(),
        );
    }
    task.insert("updatedAt".into(), json!(mcp_now()));
    let updated = Value::Object(task.clone());
    mcp_save(state, &backup).await?;
    Ok(json!({ "updated": updated }).to_string())
}

async fn mcp_complete_task(
    state: &AppState,
    auth: &AuthUser,
    args: &Value,
) -> Result<String, String> {
    let id = mcp_arg_i64(args, "id").ok_or_else(|| "id is required".to_string())?;
    let done = mcp_arg_bool(args, "done").unwrap_or(true);
    let mut backup = mcp_load(state, &auth.user_id).await?;

    let idx = backup
        .tasks
        .iter()
        .position(|t| task_numeric_id(t) == Some(id))
        .ok_or_else(|| mcp_task_missing(&backup, id))?;
    if mcp_task_hidden(&backup, &backup.tasks[idx]) {
        return Err(format!("task {id} was deleted"));
    }
    let task = backup.tasks[idx]
        .as_object_mut()
        .ok_or_else(|| "stored task is malformed".to_string())?;

    // Mirrors the app's toggle: completing clears failed + inProgress;
    // un-completing leaves the other flags untouched.
    task.insert("done".into(), json!(done));
    if done {
        task.insert("failed".into(), json!(false));
        task.insert("inProgress".into(), json!(false));
    }
    task.insert("updatedAt".into(), json!(mcp_now()));
    let updated = Value::Object(task.clone());
    mcp_save(state, &backup).await?;
    Ok(json!({ "updated": updated }).to_string())
}

async fn mcp_delete_task(
    state: &AppState,
    auth: &AuthUser,
    args: &Value,
) -> Result<String, String> {
    let id = mcp_arg_i64(args, "id").ok_or_else(|| "id is required".to_string())?;
    let mut backup = mcp_load(state, &auth.user_id).await?;
    let existed = backup.tasks.iter().any(|t| task_numeric_id(t) == Some(id));
    if !existed && !backup.deleted_tasks.contains_key(&id.to_string()) {
        return Err(mcp_task_missing(&backup, id));
    }
    // Tombstone (what the app's reconcile consumes) + drop it from the array.
    backup
        .deleted_tasks
        .insert(id.to_string(), mcp_now());
    backup.tasks.retain(|t| t.get("id").and_then(|v| v.as_i64()) != Some(id));
    mcp_save(state, &backup).await?;
    Ok(json!({ "deleted": id }).to_string())
}

// ─── MCP v2 helpers and tools ─────────────────────────────────────────────────

/// Strict "YYYY-MM-DD" check: exact shape and a real calendar date.
fn mcp_valid_day(s: &str) -> bool {
    if s.len() != 10 || OffsetDateTime::parse(&format!("{s}T00:00:00Z"), &Rfc3339).is_err() {
        return false;
    }
    s.chars()
        .enumerate()
        .all(|(i, c)| if i == 4 || i == 7 { c == '-' } else { c.is_ascii_digit() })
}

/// Shifts a "YYYY-MM-DD" day by `delta` days.
fn mcp_shift_day(day: &str, delta: i64) -> Option<String> {
    if !mcp_valid_day(day) {
        return None;
    }
    let base = OffsetDateTime::parse(&format!("{day}T00:00:00Z"), &Rfc3339).ok()?;
    let shifted = base.checked_add(Duration::days(delta))?;
    Some(mcp_day_key(&shifted.format(&Rfc3339).ok()?))
}

/// Moves an RFC3339 timestamp to another day, keeping its time of day and suffix.
fn mcp_move_to_day(ts: &str, day: &str) -> Option<String> {
    if !mcp_valid_day(day) || !mcp_valid_day(ts.get(..10)?) {
        return None;
    }
    Some(format!("{day}{}", ts.get(10..)?))
}

/// Optional array of integer task ids (numbers or numeric strings).
fn mcp_ids_arg(args: &Value, key: &str) -> Result<Option<Vec<i64>>, String> {
    let Some(raw) = args.get(key) else {
        return Ok(None);
    };
    let arr = raw
        .as_array()
        .ok_or_else(|| format!("{key} must be an array of task ids"))?;
    let mut out = Vec::with_capacity(arr.len());
    for v in arr {
        let id = match v {
            Value::Number(n) => n.as_i64(),
            Value::String(s) => s.trim().parse::<i64>().ok(),
            _ => None,
        }
        .ok_or_else(|| format!("{key} must contain only integer task ids"))?;
        out.push(id);
    }
    Ok(Some(out))
}

fn mcp_is_archived(task: &Value) -> bool {
    task.get("done").and_then(|v| v.as_bool()).unwrap_or(false)
        || task.get("failed").and_then(|v| v.as_bool()).unwrap_or(false)
}

/// Case-insensitive substring match on title, steps and skill step titles.
/// `needle` must already be lowercase.
fn mcp_matches_query(task: &Value, needle: &str) -> bool {
    let hit = |s: Option<&str>| s.is_some_and(|s| s.to_lowercase().contains(needle));
    if hit(task.get("title").and_then(|v| v.as_str())) {
        return true;
    }
    let in_list = |key: &str| {
        task.get(key)
            .and_then(|v| v.as_array())
            .is_some_and(|arr| {
                arr.iter().any(|s| {
                    hit(s.as_str()) || hit(s.get("title").and_then(|v| v.as_str()))
                })
            })
    };
    in_list("steps") || in_list("skillSteps")
}

/// Totals for tasks scheduled between `from` and `to` (inclusive, "YYYY-MM-DD").
fn mcp_stats_for(tasks: &[Value], from: &str, to: &str) -> Value {
    let (mut total, mut done, mut failed) = (0i64, 0i64, 0i64);
    // [regular, learning] = (total, done)
    let mut cat = [(0i64, 0i64); 2];
    for t in tasks {
        let Some(day) = t.get("remindAt").and_then(|v| v.as_str()).map(mcp_day_key) else {
            continue;
        };
        if day.as_str() < from || day.as_str() > to {
            continue;
        }
        let is_done = t.get("done").and_then(|v| v.as_bool()).unwrap_or(false);
        let is_failed = t.get("failed").and_then(|v| v.as_bool()).unwrap_or(false);
        let idx = if t.get("category").and_then(|v| v.as_str()) == Some("learning") {
            1
        } else {
            0
        };
        total += 1;
        cat[idx].0 += 1;
        if is_done {
            done += 1;
            cat[idx].1 += 1;
        } else if is_failed {
            failed += 1;
        }
    }
    let percent = if total == 0 { 0 } else { (done * 100 + total / 2) / total };
    json!({
        "from": from,
        "to": to,
        "total": total,
        "done": done,
        "failed": failed,
        "pending": total - done - failed,
        "completion_percent": percent,
        "by_category": {
            "regular": { "total": cat[0].0, "done": cat[0].1 },
            "learning": { "total": cat[1].0, "done": cat[1].1 }
        }
    })
}

async fn mcp_get_daily_report(
    state: &AppState,
    auth: &AuthUser,
    args: &Value,
) -> Result<String, String> {
    let today = mcp_today_key();
    let day = match mcp_arg_str(args, "date") {
        Some(d) if mcp_valid_day(d) => d.to_string(),
        Some(d) => return Err(format!("date must be YYYY-MM-DD, got '{d}'")),
        None => today.clone(),
    };
    let backup = mcp_load(state, &auth.user_id).await?;
    // Minutes-of-day cutoff for "missed" tasks: past days have fully elapsed,
    // future days have not started yet.
    let now_minutes = if day < today {
        24 * 60
    } else if day > today {
        -1
    } else {
        use time::Timelike;
        let now = OffsetDateTime::now_utc();
        now.hour() as i32 * 60 + now.minute() as i32
    };
    let live = build_daily_report(&backup, &day, now_minutes);
    let db = require_db(state).map_err(|e| e.1)?;
    let stored = db
        .collection::<Document>("daily_reports")
        .find_one(doc! { "user_id": &auth.user_id, "report_date": &day })
        .await
        .map_err(|e| format!("Database error: {e}"))?
        .and_then(|d| d.get_str("content").ok().map(str::to_string));
    Ok(json!({ "date": day, "stored_report": stored, "live_report": live }).to_string())
}

async fn mcp_get_task(state: &AppState, auth: &AuthUser, args: &Value) -> Result<String, String> {
    let id = mcp_arg_i64(args, "id").ok_or_else(|| "id is required".to_string())?;
    let backup = mcp_load(state, &auth.user_id).await?;
    let task = backup
        .tasks
        .iter()
        .find(|t| task_numeric_id(t) == Some(id))
        .ok_or_else(|| mcp_task_missing(&backup, id))?;
    if mcp_task_hidden(&backup, task) {
        return Err(format!("task {id} was deleted"));
    }
    Ok(json!({ "task": task }).to_string())
}

async fn mcp_search(state: &AppState, auth: &AuthUser, args: &Value) -> Result<String, String> {
    let query = mcp_arg_str(args, "query")
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .ok_or_else(|| "query is required".to_string())?
        .to_lowercase();
    let include_archive = mcp_arg_bool(args, "include_archive").unwrap_or(true);
    let backup = mcp_load(state, &auth.user_id).await?;
    let mut list: Vec<Value> = mcp_visible(&backup)
        .into_iter()
        .filter(|t| include_archive || !mcp_is_archived(t))
        .filter(|t| mcp_matches_query(t, &query))
        .collect();
    mcp_sort_by_remind(&mut list, false);
    list.truncate(mcp_limit(args, 50));
    Ok(json!({ "query": query, "count": list.len(), "tasks": list }).to_string())
}

async fn mcp_stats(state: &AppState, auth: &AuthUser, args: &Value) -> Result<String, String> {
    let to = match mcp_arg_str(args, "to") {
        Some(d) if mcp_valid_day(d) => d.to_string(),
        Some(d) => return Err(format!("to must be YYYY-MM-DD, got '{d}'")),
        None => mcp_today_key(),
    };
    let from = match mcp_arg_str(args, "from") {
        Some(d) if mcp_valid_day(d) => d.to_string(),
        Some(d) => return Err(format!("from must be YYYY-MM-DD, got '{d}'")),
        None => mcp_shift_day(&to, -6).ok_or_else(|| "invalid range".to_string())?,
    };
    if from > to {
        return Err("from must be on or before to".into());
    }
    if mcp_shift_day(&from, 366).is_some_and(|limit| to > limit) {
        return Err("range is limited to 366 days".into());
    }
    let backup = mcp_load(state, &auth.user_id).await?;
    Ok(mcp_stats_for(&mcp_visible(&backup), &from, &to).to_string())
}

async fn mcp_reschedule_overdue(
    state: &AppState,
    auth: &AuthUser,
    args: &Value,
) -> Result<String, String> {
    let today = mcp_today_key();
    let to = match mcp_arg_str(args, "to_date") {
        Some(d) if mcp_valid_day(d) => d.to_string(),
        Some(d) => return Err(format!("to_date must be YYYY-MM-DD, got '{d}'")),
        None => return Err("to_date is required (YYYY-MM-DD)".into()),
    };
    if to < today {
        return Err("to_date must be today or later".into());
    }
    let wanted = mcp_ids_arg(args, "ids")?;
    let mut backup = mcp_load(state, &auth.user_id).await?;
    let now = mcp_now();

    // Pending tasks only. Without ids: every task scheduled before today.
    // With ids: exactly those pending tasks, whatever their date.
    let targets: Vec<usize> = (0..backup.tasks.len())
        .filter(|&i| {
            let t = &backup.tasks[i];
            if mcp_task_hidden(&backup, t) || mcp_is_archived(t) {
                return false;
            }
            let Some(id) = task_numeric_id(t) else {
                return false;
            };
            match &wanted {
                Some(ids) => ids.contains(&id),
                None => t
                    .get("remindAt")
                    .and_then(|v| v.as_str())
                    .map(mcp_day_key)
                    .is_some_and(|d| d < today),
            }
        })
        .collect();

    let mut moved: Vec<i64> = Vec::new();
    for i in targets {
        let Some(id) = task_numeric_id(&backup.tasks[i]) else {
            continue;
        };
        let Some(task) = backup.tasks[i].as_object_mut() else {
            continue;
        };
        let Some(old_at) = task.get("remindAt").and_then(|v| v.as_str()).map(str::to_string) else {
            continue;
        };
        let Some(new_at) = mcp_move_to_day(&old_at, &to) else {
            continue;
        };
        let new_until = task
            .get("remindUntil")
            .and_then(|v| v.as_str())
            .and_then(|u| mcp_move_to_day(u, &to));
        task.insert("remindAt".into(), json!(new_at));
        if let Some(until) = new_until {
            task.insert("remindUntil".into(), json!(until));
        }
        task.insert("updatedAt".into(), json!(now));
        moved.push(id);
    }

    if !moved.is_empty() {
        mcp_save(state, &backup).await?;
    }
    let not_moved: Vec<i64> = wanted
        .unwrap_or_default()
        .into_iter()
        .filter(|id| !moved.contains(id))
        .collect();
    Ok(json!({
        "to_date": to,
        "count": moved.len(),
        "moved": moved,
        "not_moved_ids": not_moved
    })
    .to_string())
}

async fn mcp_bulk_complete(state: &AppState, auth: &AuthUser, args: &Value) -> Result<String, String> {
    let ids = mcp_ids_arg(args, "ids")?.ok_or_else(|| "ids is required (array of task ids)".to_string())?;
    if ids.is_empty() {
        return Err("ids must not be empty".into());
    }
    if ids.len() > 100 {
        return Err("ids is limited to 100 per call".into());
    }
    let done = mcp_arg_bool(args, "done").unwrap_or(true);
    let mut backup = mcp_load(state, &auth.user_id).await?;
    let now = mcp_now();
    let mut updated: Vec<i64> = Vec::new();
    let mut errors: Vec<Value> = Vec::new();

    for id in ids {
        let Some(idx) = backup
            .tasks
            .iter()
            .position(|t| task_numeric_id(t) == Some(id))
        else {
            errors.push(json!({ "id": id, "error": "not found" }));
            continue;
        };
        if mcp_task_hidden(&backup, &backup.tasks[idx]) {
            errors.push(json!({ "id": id, "error": "deleted" }));
            continue;
        }
        let Some(task) = backup.tasks[idx].as_object_mut() else {
            errors.push(json!({ "id": id, "error": "stored task is malformed" }));
            continue;
        };
        // Same toggle rules as milos_complete_task.
        task.insert("done".into(), json!(done));
        if done {
            task.insert("failed".into(), json!(false));
            task.insert("inProgress".into(), json!(false));
        }
        task.insert("updatedAt".into(), json!(now));
        updated.push(id);
    }

    if !updated.is_empty() {
        mcp_save(state, &backup).await?;
    }
    Ok(json!({ "done": done, "count": updated.len(), "updated": updated, "errors": errors }).to_string())
}

// ─── MCP tool catalog ─────────────────────────────────────────────────────────

/// Full tool guide, embedded at build time so the server needs no extra files.
const MCP_GUIDE: &str = include_str!("mcp_guide.md");
const MCP_GUIDE_URI: &str = "milos://guide";
const MCP_GUIDE_MIME: &str = "text/markdown";

fn mcp_resources() -> Vec<Value> {
    vec![json!({
        "uri": MCP_GUIDE_URI,
        "name": "MILOS MCP guide",
        "description": "What each MILOS tool does, its arguments, and how to use it.",
        "mimeType": MCP_GUIDE_MIME
    })]
}

fn mcp_resource_text(uri: &str) -> Option<&'static str> {
    (uri == MCP_GUIDE_URI).then_some(MCP_GUIDE)
}

fn mcp_tool_names() -> Vec<&'static str> {
    vec![
        "milos_today",
        "milos_list_tasks",
        "milos_list_archive",
        "milos_list_skills",
        "milos_get_progress",
        "milos_create_task",
        "milos_update_task",
        "milos_complete_task",
        "milos_delete_task",
        "milos_get_daily_report",
        "milos_get_task",
        "milos_search",
        "milos_stats",
        "milos_reschedule_overdue",
        "milos_bulk_complete",
    ]
}

fn mcp_tools() -> Vec<Value> {
    vec![
        json!({
            "name": "milos_today",
            "description": "Get the MILOS agenda for one day (default: today, UTC): pending tasks sorted oldest-first plus counts of pending/done/failed. Use this first for an overview.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "date": { "type": "string", "description": "YYYY-MM-DD (UTC). Defaults to today." }
                }
            }
        }),
        json!({
            "name": "milos_list_tasks",
            "description": "List MILOS tasks with filters, sorted oldest-first. status: pending (default) | done | failed | overdue | all. category: regular (default) | learning (skills).",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "status": { "type": "string", "enum": ["pending", "done", "failed", "overdue", "all"] },
                    "date": { "type": "string", "description": "YYYY-MM-DD (UTC) filter on scheduled date" },
                    "category": { "type": "string", "enum": ["regular", "learning"] },
                    "limit": { "type": "integer", "minimum": 1, "maximum": 200, "default": 50 }
                }
            }
        }),
        json!({
            "name": "milos_list_archive",
            "description": "List archived MILOS tasks (completed and/or failed), like the app's Archive screen, sorted newest-first. Optional date scopes to a single day.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "date": { "type": "string", "description": "YYYY-MM-DD (UTC) — archive of that day only" },
                    "include": { "type": "string", "enum": ["all", "done", "failed"], "default": "all" },
                    "limit": { "type": "integer", "minimum": 1, "maximum": 200, "default": 50 }
                }
            }
        }),
        json!({
            "name": "milos_list_skills",
            "description": "List MILOS skills (tasks with category=learning): milestone steps, progress percent, schedule and status.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "include_done": { "type": "boolean", "default": true, "description": "Include completed skills" },
                    "limit": { "type": "integer", "minimum": 1, "maximum": 200, "default": 50 }
                }
            }
        }),
        json!({
            "name": "milos_get_progress",
            "description": "Get MILOS progress data: daily streak, week history, prayer counts by day, custom streaks and custom habits.",
            "inputSchema": { "type": "object", "properties": {} }
        }),
        json!({
            "name": "milos_create_task",
            "description": "Create a MILOS task (or a skill with category=learning). Scheduled at remind_at (default now, UTC) so it shows in Today. Importance: normal | important | high.",
            "inputSchema": {
                "type": "object",
                "required": ["title"],
                "properties": {
                    "title": { "type": "string", "minLength": 1, "maxLength": 500 },
                    "remind_at": { "type": "string", "description": "RFC3339 timestamp, e.g. 2026-12-22T18:30:00Z. Default: now." },
                    "remind_until": { "type": "string", "description": "RFC3339 end time. Default: remind_at + 1 hour." },
                    "importance": { "type": "string", "enum": ["normal", "important", "high", "necessary", "superNecessary"] },
                    "repeat": { "type": "string", "enum": ["none", "daily", "weekly", "monthly", "custom"] },
                    "custom_repeat_every": { "type": "integer", "minimum": 1, "maximum": 999 },
                    "custom_repeat_unit": { "type": "string", "enum": ["days", "weeks", "months"] },
                    "category": { "type": "string", "enum": ["regular", "learning"] },
                    "steps": { "type": "array", "items": { "type": "string" } },
                    "skill_steps": { "type": "array", "items": { "type": "object", "required": ["title"], "properties": { "title": { "type": "string" }, "date": { "type": "string" }, "done": { "type": "boolean" } } } },
                    "skill_progress": { "type": "integer", "minimum": 0, "maximum": 100 },
                    "in_progress": { "type": "boolean" },
                    "nudge": { "type": "string" },
                    "finish_nudge": { "type": "string" }
                }
            }
        }),
        json!({
            "name": "milos_update_task",
            "description": "Edit fields of an existing MILOS task or skill (partial patch: send only what changes). Skill fields: skill_steps (recomputes skill_progress unless given), skill_progress. done=true also clears failed/in_progress.",
            "inputSchema": {
                "type": "object",
                "required": ["id"],
                "properties": {
                    "id": { "type": "integer" },
                    "title": { "type": "string", "minLength": 1, "maxLength": 500 },
                    "remind_at": { "type": "string", "description": "RFC3339" },
                    "remind_until": { "type": "string", "description": "RFC3339" },
                    "importance": { "type": "string", "enum": ["normal", "important", "high", "necessary", "superNecessary"] },
                    "repeat": { "type": "string", "enum": ["none", "daily", "weekly", "monthly", "custom"] },
                    "custom_repeat_every": { "type": "integer", "minimum": 1, "maximum": 999 },
                    "custom_repeat_unit": { "type": "string", "enum": ["days", "weeks", "months"] },
                    "schedule_mode": { "type": "string", "enum": ["range", "fixed"] },
                    "super_reminder_interval_minutes": { "type": "integer", "minimum": 1, "maximum": 1440 },
                    "category": { "type": "string", "enum": ["regular", "learning"] },
                    "done": { "type": "boolean" },
                    "failed": { "type": "boolean" },
                    "in_progress": { "type": "boolean" },
                    "steps": { "type": "array", "items": { "type": "string" } },
                    "completed_steps": { "type": "array", "items": { "type": "integer" } },
                    "skill_steps": { "type": "array", "items": { "type": "object", "required": ["title"], "properties": { "title": { "type": "string" }, "date": { "type": "string" }, "done": { "type": "boolean" } } } },
                    "skill_progress": { "type": "integer", "minimum": 0, "maximum": 100 },
                    "nudge": { "type": "string" },
                    "finish_nudge": { "type": "string" }
                }
            }
        }),
        json!({
            "name": "milos_complete_task",
            "description": "Mark a MILOS task done (default) or undo completion with done=false. Completing also clears failed and in_progress flags.",
            "inputSchema": {
                "type": "object",
                "required": ["id"],
                "properties": {
                    "id": { "type": "integer" },
                    "done": { "type": "boolean", "default": true }
                }
            }
        }),
        json!({
            "name": "milos_delete_task",
            "description": "Delete a MILOS task or skill. Safe soft-delete: records a tombstone so it disappears from the app and future syncs.",
            "inputSchema": {
                "type": "object",
                "required": ["id"],
                "properties": { "id": { "type": "integer" } }
            }
        }),
        json!({
            "name": "milos_get_daily_report",
            "description": "Get the MILOS daily report for one day (default: today, UTC): completed, failed and missed tasks, habits, prayers and streak. Returns the stored report text when one exists, plus a live summary.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "date": { "type": "string", "description": "YYYY-MM-DD (UTC). Defaults to today." }
                }
            }
        }),
        json!({
            "name": "milos_get_task",
            "description": "Get the full details of one MILOS task or skill by id, including steps, skill steps, flags and schedule.",
            "inputSchema": {
                "type": "object",
                "required": ["id"],
                "properties": { "id": { "type": "integer" } }
            }
        }),
        json!({
            "name": "milos_search",
            "description": "Search MILOS tasks and skills by text in the title, steps or skill steps (case-insensitive). Set include_archive=false to skip completed and failed tasks.",
            "inputSchema": {
                "type": "object",
                "required": ["query"],
                "properties": {
                    "query": { "type": "string", "minLength": 1, "maxLength": 200 },
                    "include_archive": { "type": "boolean", "default": true },
                    "limit": { "type": "integer", "minimum": 1, "maximum": 200, "default": 50 }
                }
            }
        }),
        json!({
            "name": "milos_stats",
            "description": "Summarize MILOS tasks scheduled in a date range (inclusive, UTC): totals, done, failed, pending, completion percent and split by regular tasks vs skills. Defaults to the last 7 days ending today.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "from": { "type": "string", "description": "YYYY-MM-DD (UTC)" },
                    "to": { "type": "string", "description": "YYYY-MM-DD (UTC)" }
                }
            }
        }),
        json!({
            "name": "milos_reschedule_overdue",
            "description": "Move pending overdue MILOS tasks to a new day, keeping their time of day (catch-up flow). Without ids it moves every pending task scheduled before today; with ids it moves exactly those pending tasks. Completed and failed tasks are never moved.",
            "inputSchema": {
                "type": "object",
                "required": ["to_date"],
                "properties": {
                    "to_date": { "type": "string", "description": "YYYY-MM-DD (UTC), today or later" },
                    "ids": { "type": "array", "items": { "type": "integer" } }
                }
            }
        }),
        json!({
            "name": "milos_bulk_complete",
            "description": "Mark several MILOS tasks or skills done (or undo with done=false) in one call. Returns per-id errors for unknown or deleted ids. Limited to 100 ids per call.",
            "inputSchema": {
                "type": "object",
                "required": ["ids"],
                "properties": {
                    "ids": { "type": "array", "items": { "type": "integer" }, "minItems": 1, "maxItems": 100 },
                    "done": { "type": "boolean", "default": true }
                }
            }
        }),
    ]
}

// ─── MCP tests ────────────────────────────────────────────────────────────────

#[cfg(test)]
mod mcp_tests {
    use super::*;

    fn backup_with(tasks: Vec<Value>, deleted: HashMap<String, String>) -> BackupDoc {
        BackupDoc {
            user_id: "u1".into(),
            tasks,
            progress: json!({}),
            deleted_tasks: deleted,
            updated_at: None,
        }
    }

    fn task_json(id: i64, remind_at: &str, updated_at: Option<&str>) -> Value {
        let mut t = json!({
            "id": id,
            "title": format!("task {id}"),
            "remindAt": remind_at,
            "remindUntil": remind_at,
            "done": false,
        });
        if let Some(ts) = updated_at {
            t["updatedAt"] = json!(ts);
        }
        t
    }

    #[test]
    fn day_key_takes_date_prefix() {
        assert_eq!(mcp_day_key("2026-12-22T23:59:59.000Z"), "2026-12-22");
        assert_eq!(mcp_day_key("2026-01-05T00:00:00+00:00"), "2026-01-05");
    }

    #[test]
    fn now_is_rfc3339_and_parses_back() {
        let now = mcp_now();
        assert!(mcp_parse_ts(&now).is_some(), "unparsable: {now}");
        assert!(!now.ends_with("+00:00"), "UTC should be Z-normalized: {now}");
    }

    #[test]
    fn visible_hides_tombstoned_tasks() {
        let mut deleted = HashMap::new();
        deleted.insert("2".into(), "2026-12-22T10:00:00.000Z".into());
        // task2 updated BEFORE deletion → hidden
        // task3 updated AFTER deletion → visible
        // task4 tombstoned but no updatedAt → hidden (app rule)
        deleted.insert("4".into(), "2026-12-22T10:00:00.000Z".into());
        let b = backup_with(
            vec![
                task_json(1, "2026-12-22T09:00:00.000Z", Some("2026-12-20T09:00:00.000Z")),
                task_json(2, "2026-12-22T09:00:00.000Z", Some("2026-12-21T09:00:00.000Z")),
                task_json(3, "2026-12-22T09:00:00.000Z", Some("2026-12-23T09:00:00.000Z")),
                task_json(4, "2026-12-22T09:00:00.000Z", None),
            ],
            deleted,
        );
        let ids: Vec<i64> = mcp_visible(&b)
            .iter()
            .filter_map(|t| t.get("id").and_then(|v| v.as_i64()))
            .collect();
        assert_eq!(ids, vec![1, 3]);
    }

    #[test]
    fn filters_by_status_day_and_category() {
        let mut done_task = task_json(1, "2026-12-20T09:00:00.000Z", None);
        done_task["done"] = json!(true);
        let mut skill = task_json(2, "2026-12-22T09:00:00.000Z", None);
        skill["category"] = json!("learning");
        let pending = task_json(3, "2026-12-22T10:00:00.000Z", None);
        let tasks = vec![done_task, skill, pending];

        let p = mcp_apply_filters(tasks.clone(), "pending", None, None);
        assert_eq!(p.len(), 2);

        let d = mcp_apply_filters(tasks.clone(), "done", None, None);
        assert_eq!(d.len(), 1);

        let day = mcp_apply_filters(tasks.clone(), "all", Some("2026-12-22"), None);
        assert_eq!(day.len(), 2);

        let skills = mcp_apply_filters(tasks.clone(), "all", None, Some("learning"));
        assert_eq!(skills.len(), 1);

    }

    #[test]
    fn overdue_matches_only_pending_past_tasks() {
        let past = task_json(1, "2020-01-01T09:00:00.000Z", None);
        let future = task_json(2, "2999-01-01T09:00:00.000Z", None);
        let mut done_task = task_json(3, "2020-01-01T09:00:00.000Z", None);
        done_task["done"] = json!(true);
        let out = mcp_apply_filters(vec![past, future, done_task], "overdue", None, None);
        assert_eq!(out.len(), 1);
        assert_eq!(out[0]["id"], 1);
    }

    #[test]
    fn next_id_is_max_plus_one() {
        assert_eq!(mcp_next_id(&[]), 1);
        let tasks = vec![task_json(3, "2026-12-22T09:00:00.000Z", None), task_json(7, "2026-12-22T09:00:00.000Z", None)];
        assert_eq!(mcp_next_id(&tasks), 8);
    }

    #[test]
    fn importance_aliases_map_to_app_enums() {
        assert_eq!(mcp_importance(None).unwrap(), "normal");
        assert_eq!(mcp_importance(Some("Important")).unwrap(), "necessary");
        assert_eq!(mcp_importance(Some("high")).unwrap(), "superNecessary");
        assert_eq!(mcp_importance(Some("superNecessary")).unwrap(), "superNecessary");
        assert!(mcp_importance(Some("urgent")).is_err());
    }

    #[test]
    fn skill_percent_rounds_like_the_app() {
        let steps = json!([
            {"title": "a", "date": "2026-12-22T00:00:00Z", "done": true},
            {"title": "b", "date": "2026-12-22T00:00:00Z", "done": false},
            {"title": "c", "date": "2026-12-22T00:00:00Z", "done": true},
            {"title": "d", "date": "2026-12-22T00:00:00Z", "done": false}
        ]);
        let arr = steps.as_array().unwrap();
        assert_eq!(mcp_skill_percent(arr), 50);
        assert_eq!(mcp_skill_percent(&[]), 0);
    }

    #[test]
    fn tool_catalog_is_unique_and_schemas_are_objects() {
        let names = mcp_tool_names();
        let tools = mcp_tools();
        assert_eq!(names.len(), tools.len());
        let mut seen = std::collections::HashSet::new();
        for tool in &tools {
            let name = tool["name"].as_str().unwrap().to_string();
            assert!(seen.insert(name.clone()), "duplicate tool {name}");
            assert!(names.contains(&name.as_str()), "tool {name} missing from names");
            assert_eq!(tool["inputSchema"]["type"], "object");
            assert!(tool["description"].as_str().unwrap().len() > 20);
        }
    }

    #[test]
    fn guide_documents_every_tool() {
        for name in mcp_tool_names() {
            assert!(MCP_GUIDE.contains(name), "guide does not mention {name}");
        }
        assert!(mcp_resource_text(MCP_GUIDE_URI).is_some());
        assert!(mcp_resource_text("milos://nope").is_none());
    }

    #[test]
    fn rpc_envelopes_are_jsonrpc2() {
        let ok = rpc_ok(json!(1), json!({"pong": true}));
        assert_eq!(ok["jsonrpc"], "2.0");
        assert_eq!(ok["id"], 1);
        assert_eq!(ok["result"]["pong"], true);
        let err = rpc_err(Value::Null, -32600, "Invalid Request");
        assert_eq!(err["error"]["code"], -32600);
        assert!(err["id"].is_null());
    }

    #[test]
    fn day_counts_split_by_state() {
        let mut a = task_json(1, "2026-12-22T09:00:00.000Z", None);
        a["done"] = json!(true);
        let mut b = task_json(2, "2026-12-22T10:00:00.000Z", None);
        b["failed"] = json!(true);
        let c = task_json(3, "2026-12-22T11:00:00.000Z", None);
        let other_day = task_json(4, "2026-12-23T11:00:00.000Z", None);
        let counts = mcp_day_counts(&[a, b, c, other_day], "2026-12-22");
        assert_eq!(counts["pending"], 1);
        assert_eq!(counts["done"], 1);
        assert_eq!(counts["failed"], 1);
    }

    #[test]
    fn day_validation_and_shifting() {
        assert!(mcp_valid_day("2026-12-28"));
        assert!(!mcp_valid_day("2026-02-30"));
        assert!(!mcp_valid_day("28/12/2026"));
        assert!(!mcp_valid_day("2026-12-28T10:00:00Z"));
        assert_eq!(mcp_shift_day("2026-12-31", 1).as_deref(), Some("2027-01-01"));
        assert_eq!(mcp_shift_day("2026-03-01", -1).as_deref(), Some("2026-02-28"));
        assert_eq!(
            mcp_move_to_day("2026-12-20T18:30:00.000Z", "2026-12-29").as_deref(),
            Some("2026-12-29T18:30:00.000Z")
        );
        assert!(mcp_move_to_day("bad", "2026-12-29").is_none());
    }

    #[test]
    fn search_matches_title_and_steps_case_insensitively() {
        let mut t = task_json(1, "2026-12-22T09:00:00.000Z", None);
        t["title"] = json!("Call the Dentist");
        t["steps"] = json!(["book slot"]);
        assert!(mcp_matches_query(&t, "dentist"));
        assert!(mcp_matches_query(&t, "book"));
        assert!(!mcp_matches_query(&t, "gym"));
    }

    #[test]
    fn stats_count_range_and_categories() {
        let mut done = task_json(1, "2026-12-22T09:00:00.000Z", None);
        done["done"] = json!(true);
        let mut skill = task_json(2, "2026-12-23T09:00:00.000Z", None);
        skill["category"] = json!("learning");
        skill["done"] = json!(true);
        let outside = task_json(3, "2026-12-30T09:00:00.000Z", None);
        let s = mcp_stats_for(&[done, skill, outside], "2026-12-20", "2026-12-28");
        assert_eq!(s["total"], 2);
        assert_eq!(s["done"], 2);
        assert_eq!(s["completion_percent"], 100);
        assert_eq!(s["by_category"]["learning"]["done"], 1);
    }

    #[test]
    fn arg_i64_accepts_strings_and_floats() {
        assert_eq!(mcp_arg_i64(&json!({"id": 7}), "id"), Some(7));
        assert_eq!(mcp_arg_i64(&json!({"id": "7"}), "id"), Some(7));
        assert_eq!(mcp_arg_i64(&json!({"id": 7.0}), "id"), Some(7));
        assert_eq!(mcp_arg_i64(&json!({}), "id"), None);
        assert_eq!(mcp_arg_i64(&json!({"id": "abc"}), "id"), None);
    }

    #[test]
    fn normalize_maps_camel_case_args() {
        let out = mcp_normalize_args(&json!({
            "taskId": "12",
            "remindAt": "2026-12-22T18:30:00Z",
            "inProgress": true,
            "title": "ok"
        }));
        assert_eq!(out["id"], json!("12"));
        assert_eq!(out["remind_at"], json!("2026-12-22T18:30:00Z"));
        assert_eq!(out["in_progress"], json!(true));
        assert_eq!(out["title"], json!("ok"));
        // canonical snake_case key wins when both forms are sent
        let both = mcp_normalize_args(&json!({"remindAt": "a", "remind_at": "b"}));
        assert_eq!(both["remind_at"], json!("b"));
    }

    #[test]
    fn stale_tombstone_does_not_hide_a_live_task() {
        let t = task_json(5, "2026-12-22T09:00:00.000Z", Some("2026-12-20T10:00:00.000Z"));
        // tombstone older than updatedAt -> task is alive (reads and writes agree)
        let alive = backup_with(
            vec![t.clone()],
            HashMap::from([("5".to_string(), "2026-12-19T00:00:00.000Z".to_string())]),
        );
        assert!(!mcp_task_hidden(&alive, &t));
        assert_eq!(mcp_visible(&alive).len(), 1);
        // tombstone newer than updatedAt -> hidden
        let dead = backup_with(
            vec![t.clone()],
            HashMap::from([("5".to_string(), "2026-12-21T00:00:00.000Z".to_string())]),
        );
        assert!(mcp_task_hidden(&dead, &t));
        assert!(mcp_visible(&dead).is_empty());
        // string id still resolves numerically
        let mut s = t.clone();
        s["id"] = json!("5");
        assert_eq!(task_numeric_id(&s), Some(5));
    }

    #[test]
    fn parse_ts_accepts_common_shapes() {
        assert!(mcp_parse_ts("2026-12-22T18:30:00Z").is_some());
        assert!(mcp_parse_ts("2026-12-22T18:30:00+01:00").is_some());
        assert!(mcp_parse_ts("2026-12-22T18:30").is_some());
        assert!(mcp_parse_ts("2026-12-22 18:30").is_some());
        assert!(mcp_parse_ts("2026-12-22T18:30:00").is_some());
        assert!(mcp_parse_ts("not a time").is_none());
    }
}

// ─── Personal API keys (MCP connectors) ───────────────────────────────────────
// Long-lived, revocable keys users mint in the app's Settings → API keys and
// paste into an AI app's connector (sent as "Authorization: Bearer <key>").
// Keys are ONLY accepted by the MCP endpoint (McpAuth), never by regular API
// routes, so a leaked key cannot clear a backup or reach admin endpoints.
// Storage: user_pats { _id, user_id, key_id (public12-hex lookup), name,
// argon2 PHC hash of the full key, created_at }.

use rand_core::RngCore;

#[derive(Serialize, Deserialize)]
struct PatDoc {
    #[serde(rename = "_id")]
    id: ObjectId,
    user_id: String,
    key_id: String,
    name: String,
    hash: String,
    created_at: BsonDateTime,
}

/// `milos_pat_<12 hex>_<52 hex>` — key_id is the public lookup handle.
fn generate_pat() -> (String, String) {
    let mut id_bytes = [0u8; 6];
    let mut secret_bytes = [0u8; 26];
    OsRng.fill_bytes(&mut id_bytes);
    OsRng.fill_bytes(&mut secret_bytes);
    let key_id: String = id_bytes.iter().map(|b| format!("{b:02x}")).collect();
    let secret: String = secret_bytes.iter().map(|b| format!("{b:02x}")).collect();
    (key_id.clone(), format!("milos_pat_{key_id}_{secret}"))
}

fn pat_key_id(token: &str) -> Option<&str> {
    let rest = token.strip_prefix("milos_pat_")?;
    let (id, secret) = rest.split_once('_')?;
    if id.len() != 12 || secret.len() < 16 {
        return None;
    }
    if !id.chars().all(|c| c.is_ascii_hexdigit()) {
        return None;
    }
    if !secret.chars().all(|c| c.is_ascii_hexdigit()) {
        return None;
    }
    Some(id)
}

fn pat_hash(key: &str) -> Result<String, ApiError> {
    let salt = SaltString::generate(&mut OsRng);
    Argon2::default()
        .hash_password(key.as_bytes(), &salt)
        .map(|h| h.to_string())
        .map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))
}

fn pat_verify(key: &str, hash: &str) -> bool {
    let parsed = match PasswordHash::new(hash) {
        Ok(p) => p,
        Err(_) => return false,
    };
    Argon2::default()
        .verify_password(key.as_bytes(), &parsed)
        .is_ok()
}

async fn verify_pat(state: &AppState, token: &str) -> Result<String, ApiError> {
    let key_id = pat_key_id(token)
        .ok_or_else(|| ApiError(StatusCode::UNAUTHORIZED, "Invalid API key".into()))?;
    let pats: Collection<PatDoc> = require_db(state)?.collection("user_pats");
    let found = pats
        .find_one(doc! { "key_id": key_id })
        .await
        .map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
    let pat = found
        .ok_or_else(|| ApiError(StatusCode::UNAUTHORIZED, "Invalid or revoked API key".into()))?;
    if !pat_verify(token, &pat.hash) {
        return Err(ApiError(
            StatusCode::UNAUTHORIZED,
            "Invalid or revoked API key".into(),
        ));
    }
    Ok(pat.user_id)
}

/// Auth for /api/mcp: accepts either the normal JWT or a personal API key.
struct McpAuth {
    user_id: String,
    email: String,
}

#[async_trait]
impl FromRequestParts<AppState> for McpAuth {
    type Rejection = ApiError;

    async fn from_request_parts(
        parts: &mut Parts,
        state: &AppState,
    ) -> Result<Self, Self::Rejection> {
        let auth_header = parts
            .headers
            .get(header::AUTHORIZATION)
            .and_then(|v| v.to_str().ok())
            .ok_or_else(|| {
                ApiError(
                    StatusCode::UNAUTHORIZED,
                    "Missing Authorization header".into(),
                )
            })?;

        let token = auth_header
            .strip_prefix("Bearer ")
            .ok_or_else(|| ApiError(StatusCode::UNAUTHORIZED, "Invalid Bearer token".into()))?;

        if token.starts_with("milos_pat_") {
            let user_id = verify_pat(state, token).await?;
            return Ok(McpAuth {
                user_id,
                email: String::new(),
            });
        }

        let decoded = decode::<Claims>(
            token,
            &DecodingKey::from_secret(state.jwt_secret.as_bytes()),
            &Validation::default(),
        )
        .map_err(|_| ApiError(StatusCode::UNAUTHORIZED, "Invalid or expired token".into()))?;

        Ok(McpAuth {
            user_id: decoded.claims.sub,
            email: decoded.claims.email,
        })
    }
}

#[derive(Deserialize)]
struct CreatePatRequest {
    name: Option<String>,
}

async fn create_pat(
    State(state): State<AppState>,
    auth: AuthUser,
    Json(payload): Json<CreatePatRequest>,
) -> Result<Json<Value>, ApiError> {
    let pats: Collection<PatDoc> = require_db(&state)?.collection("user_pats");
    let existing = pats
        .count_documents(doc! { "user_id": &auth.user_id })
        .await
        .map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
    if existing >= 10 {
        return Err(ApiError(
            StatusCode::BAD_REQUEST,
            "Key limit reached (10). Revoke an existing key first.".into(),
        ));
    }
    let name = payload
        .name
        .map(|n| n.trim().chars().take(64).collect::<String>())
        .filter(|n| !n.is_empty())
        .unwrap_or_else(|| "AI connector".into());
    let (key_id, key) = generate_pat();
    let hash = pat_hash(&key)?;
    let id = ObjectId::new();
    pats.insert_one(PatDoc {
        id,
        user_id: auth.user_id.clone(),
        key_id,
        name: name.clone(),
        hash,
        created_at: BsonDateTime::now(),
    })
    .await
    .map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
    Ok(Json(json!({ "id": id.to_hex(), "name": name, "key": key })))
}

async fn list_pats(
    State(state): State<AppState>,
    auth: AuthUser,
) -> Result<Json<Value>, ApiError> {
    let pats: Collection<PatDoc> = require_db(&state)?.collection("user_pats");
    let mut cursor = pats
        .find(doc! { "user_id": &auth.user_id })
        .await
        .map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
    let mut keys = Vec::new();
    while let Some(pat) = cursor
        .try_next()
        .await
        .map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?
    {
        keys.push(json!({
            "id": pat.id.to_hex(),
            "name": pat.name,
            "created_at": pat.created_at.timestamp_millis(),
        }));
    }
    Ok(Json(json!({ "keys": keys })))
}

async fn delete_pat(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<String>,
) -> Result<Json<Value>, ApiError> {
    let object_id = ObjectId::parse_str(&id)
        .map_err(|_| ApiError(StatusCode::BAD_REQUEST, "Invalid key id".into()))?;
    let pats: Collection<PatDoc> = require_db(&state)?.collection("user_pats");
    let result = pats
        .delete_one(doc! { "_id": object_id, "user_id": &auth.user_id })
        .await
        .map_err(|e| ApiError(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
    if result.deleted_count == 0 {
        return Err(ApiError(StatusCode::NOT_FOUND, "Key not found".into()));
    }
    Ok(Json(json!({ "ok": true })))
}

#[cfg(test)]
mod pat_tests {
    use super::*;

    #[test]
    fn generated_pat_has_expected_shape() {
        let (key_id, key) = generate_pat();
        assert_eq!(key_id.len(), 12);
        assert!(key_id.chars().all(|c| c.is_ascii_hexdigit()));
        assert!(key.starts_with("milos_pat_"));
        assert_eq!(pat_key_id(&key), Some(key_id.as_str()));
        let secret = key.split('_').nth(3).expect("secret segment");
        assert_eq!(secret.len(), 52);
        assert!(secret.chars().all(|c| c.is_ascii_hexdigit()));
    }

    #[test]
    fn pat_key_id_rejects_malformed_tokens() {
        assert_eq!(pat_key_id("milos_pat_abc"), None);
        assert_eq!(pat_key_id("short"), None);
        assert_eq!(pat_key_id("milos_pat_zzzzzzzzzzzz_deadbeefcafe"), None);
        assert_eq!(pat_key_id("milos_pat_123456789abc"), None);
        assert_eq!(pat_key_id("milos_pat_123456789abc_1"), None);
    }

    #[test]
    fn pat_hash_roundtrip() {
        let (_, key) = generate_pat();
        let hash = match pat_hash(&key) {
            Ok(h) => h,
            Err(_) => panic!("hashing failed"),
        };
        assert!(pat_verify(&key, &hash));
        let (_, other) = generate_pat();
        assert!(!pat_verify(&other, &hash));
        assert!(!pat_verify(&key, "not-a-hash"));
    }
}
