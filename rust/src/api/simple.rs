use flutter_rust_bridge::frb;
use std::{
    collections::HashMap,
    sync::{Mutex, OnceLock},
};
use yasomi_engine::CancellationToken;

struct DownloadJob {
    token: CancellationToken,
    bytes: u64,
    total: Option<u64>,
}
fn jobs() -> &'static Mutex<HashMap<String, DownloadJob>> {
    static JOBS: OnceLock<Mutex<HashMap<String, DownloadJob>>> = OnceLock::new();
    JOBS.get_or_init(|| Mutex::new(HashMap::new()))
}

pub async fn media_bytes(provider: String, url: String) -> Result<Vec<u8>, String> {
    static SLOTS: OnceLock<tokio::sync::Semaphore> = OnceLock::new();
    let _slot = SLOTS
        .get_or_init(|| tokio::sync::Semaphore::new(4))
        .acquire()
        .await
        .map_err(|_| "media workers unavailable")?;
    static MEDIA_GATE: OnceLock<tokio::sync::Semaphore> = OnceLock::new();
    let _permit = MEDIA_GATE
        .get_or_init(|| tokio::sync::Semaphore::new(4))
        .acquire()
        .await
        .map_err(|_| "media loader stopped")?;
    yasomi_engine::api::cached_media_bytes(provider, url, 12 * 1024 * 1024)
        .await
        .map_err(|e| e.to_string())
}

pub async fn configure_media_cache(bytes: u32, ttl_seconds: u32) -> Result<(), String> {
    yasomi_engine::api::configure_media_cache(bytes as usize, ttl_seconds as u64)
}
pub async fn clear_media_cache() -> Result<(), String> {
    yasomi_engine::api::clear_media_cache()
}
pub async fn present_results_json(request: String) -> Result<String, String> {
    tokio::task::spawn_blocking(move || yasomi_engine::api::present_results_json(request))
        .await
        .map_err(|_| "presentation worker stopped")?
}

pub async fn download_json(
    media: String,
    directory: String,
    filename: String,
    job_id: String,
) -> Result<String, String> {
    if job_id.is_empty() || job_id.len() > 128 || media.len() > 131_072 {
        return Err("invalid download request".into());
    }
    let media: yasomi_engine::Media =
        serde_json::from_str(&media).map_err(|_| "invalid media metadata")?;
    let token = CancellationToken::new();
    {
        let mut jobs = jobs().lock().map_err(|_| "download state unavailable")?;
        if jobs.len() >= 16 || jobs.contains_key(&job_id) {
            return Err("too many active downloads".into());
        }
        jobs.insert(
            job_id.clone(),
            DownloadJob {
                token: token.clone(),
                bytes: 0,
                total: None,
            },
        );
    }
    let result = yasomi_engine::download::download(
        &media,
        std::path::Path::new(&directory),
        &filename,
        &token,
        |bytes, total| {
            if let Ok(mut jobs) = jobs().lock() {
                if let Some(job) = jobs.get_mut(&job_id) {
                    job.bytes = bytes;
                    job.total = total;
                }
            }
        },
    )
    .await;
    if let Ok(mut jobs) = jobs().lock() {
        jobs.remove(&job_id);
    }
    let receipt = result.map_err(|e| e.to_string())?;
    Ok(serde_json::json!({"path": receipt.path.to_string_lossy(), "bytes": receipt.bytes, "sha256": receipt.sha256}).to_string())
}

pub async fn cancel_download(job_id: String) -> bool {
    if let Ok(jobs) = jobs().lock() {
        if let Some(job) = jobs.get(&job_id) {
            job.token.cancel();
            return true;
        }
    }
    false
}

pub async fn download_progress(job_id: String) -> String {
    if let Ok(jobs) = jobs().lock() {
        if let Some(job) = jobs.get(&job_id) {
            return serde_json::json!({"bytes":job.bytes,"total":job.total}).to_string();
        }
    }
    "{}".into()
}

pub async fn providers_json() -> String {
    yasomi_engine::api::providers_json()
}

pub async fn search_json(request: String) -> Result<String, String> {
    yasomi_engine::api::search_json(request).await
}

fn searches() -> &'static Mutex<HashMap<String, CancellationToken>> {
    static SEARCHES: OnceLock<Mutex<HashMap<String, CancellationToken>>> = OnceLock::new();
    SEARCHES.get_or_init(|| Mutex::new(HashMap::new()))
}
pub async fn search_cancellable_json(request: String, job_id: String) -> Result<String, String> {
    static ENGINE: OnceLock<yasomi_engine::Engine> = OnceLock::new();
    if request.len() > 32768 || job_id.is_empty() || job_id.len() > 128 {
        return Err("invalid search request".into());
    }
    let request: yasomi_engine::SearchRequest =
        serde_json::from_str(&request).map_err(|_| "invalid search request")?;
    let engine = match ENGINE.get() {
        Some(engine) => engine,
        None => {
            let engine = yasomi_engine::Engine::new().map_err(|e| e.to_string())?;
            let _ = ENGINE.set(engine);
            ENGINE.get().expect("engine initialized")
        }
    };
    let token = CancellationToken::new();
    {
        let mut active = searches().lock().map_err(|_| "search state unavailable")?;
        if active.len() >= 32 || active.contains_key(&job_id) {
            return Err("too many pending searches".into());
        }
        active.insert(job_id.clone(), token.clone());
    }
    let result = engine.search(request, token).await;
    if let Ok(mut active) = searches().lock() {
        active.remove(&job_id);
    }
    serde_json::to_string(&result.map_err(|e| e.to_string())?)
        .map_err(|_| "invalid search response".into())
}
pub async fn cancel_search(job_id: String) -> bool {
    if let Ok(active) = searches().lock() {
        if let Some(token) = active.get(&job_id) {
            token.cancel();
            return true;
        }
    }
    false
}

#[frb(init)]
pub fn init_app() {
    flutter_rust_bridge::setup_default_user_utils();
}
