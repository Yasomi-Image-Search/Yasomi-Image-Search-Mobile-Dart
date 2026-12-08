use flutter_rust_bridge::frb;
use std::{
    collections::HashMap,
    sync::{Mutex, OnceLock},
};
use yasomi_engine::CancellationToken;

struct DownloadJob {
    token: CancellationToken,
    started: bool,
    bytes: u64,
    total: Option<u64>,
}
fn jobs() -> &'static Mutex<HashMap<String, DownloadJob>> {
    static JOBS: OnceLock<Mutex<HashMap<String, DownloadJob>>> = OnceLock::new();
    JOBS.get_or_init(|| Mutex::new(HashMap::new()))
}

fn media_jobs() -> &'static Mutex<HashMap<String, CancellationToken>> {
    static JOBS: OnceLock<Mutex<HashMap<String, CancellationToken>>> = OnceLock::new();
    JOBS.get_or_init(|| Mutex::new(HashMap::new()))
}

#[frb(sync)]
pub fn register_media_job(job_id: String) -> Result<(), String> {
    if job_id.is_empty() || job_id.len() > 128 {
        return Err("invalid media job".into());
    }
    let mut jobs = media_jobs().lock().map_err(|_| "media state unavailable")?;
    if jobs.len() >= 128 || jobs.contains_key(&job_id) {
        return Err("too many pending media requests".into());
    }
    jobs.insert(job_id, CancellationToken::new());
    Ok(())
}

#[frb(sync)]
pub fn cancel_media_job(job_id: String) -> bool {
    if let Ok(jobs) = media_jobs().lock() {
        if let Some(token) = jobs.get(&job_id) {
            token.cancel();
            return true;
        }
    }
    false
}

pub async fn media_bytes(provider: String, url: String, job_id: String) -> Result<Vec<u8>, String> {
    let token = media_jobs()
        .lock()
        .map_err(|_| "media state unavailable")?
        .get(&job_id)
        .cloned()
        .ok_or("unknown media job")?;
    static SLOTS: OnceLock<tokio::sync::Semaphore> = OnceLock::new();
    let result = tokio::select! {
        biased;
        _ = token.cancelled() => Err("media request cancelled".into()),
        value = async {
            let _slot = SLOTS.get_or_init(|| tokio::sync::Semaphore::new(4))
                .acquire().await.map_err(|_| "media workers unavailable")?;
            yasomi_engine::api::cached_media_bytes(provider, url, 12 * 1024 * 1024)
                .await.map_err(|e| e.to_string())
        } => value,
    };
    if let Ok(mut jobs) = media_jobs().lock() {
        jobs.remove(&job_id);
    }
    result
}

pub async fn check_updates_json(
    current_version: String,
    prerelease: bool,
    trusted_key: String,
) -> Result<String, String> {
    tokio::task::spawn_blocking(move || {
        let channel = if prerelease {
            yasomi_installer::updates::Channel::Prerelease
        } else {
            yasomi_installer::updates::Channel::Stable
        };
        let release = yasomi_installer::updates::check(&current_version, channel, &trusted_key)
            .map_err(|e| e.to_string())?;
        serde_json::to_string(&release).map_err(|_| "invalid update response".into())
    })
    .await
    .map_err(|_| "update worker unavailable")?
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

#[frb(sync)]
pub fn register_download_job(job_id: String) -> Result<(), String> {
    if job_id.is_empty() || job_id.len() > 128 {
        return Err("invalid download job".into());
    }
    let mut jobs = jobs().lock().map_err(|_| "download state unavailable")?;
    if jobs.len() >= 16 || jobs.contains_key(&job_id) {
        return Err("too many pending downloads".into());
    }
    jobs.insert(
        job_id,
        DownloadJob {
            token: CancellationToken::new(),
            started: false,
            bytes: 0,
            total: None,
        },
    );
    Ok(())
}

pub async fn download_json(
    media: String,
    directory: String,
    filename: String,
    job_id: String,
) -> Result<String, String> {
    let token = {
        let mut jobs = jobs().lock().map_err(|_| "download state unavailable")?;
        let job = jobs.get_mut(&job_id).ok_or("unknown download job")?;
        if job.started {
            return Err("download job already started".into());
        }
        job.started = true;
        job.token.clone()
    };
    let result = async {
        if token.is_cancelled() {
            return Err("download cancelled".to_string());
        }
        if media.len() > 131_072 {
            return Err("invalid download request".into());
        }
        let media: yasomi_engine::Media = serde_json::from_str(&media)
            .map_err(|_| "invalid media metadata".to_string())?;
        let receipt = yasomi_engine::download::download(
            &media, std::path::Path::new(&directory), &filename, &token,
            |bytes, total| {
                if let Ok(mut jobs) = jobs().lock() {
                    if let Some(job) = jobs.get_mut(&job_id) {
                        job.bytes = bytes;
                        job.total = total;
                    }
                }
            },
        ).await.map_err(|e| e.to_string())?;
        Ok(serde_json::json!({"path": receipt.path.to_string_lossy(), "bytes": receipt.bytes, "sha256": receipt.sha256}).to_string())
    }.await;
    if let Ok(mut jobs) = jobs().lock() {
        jobs.remove(&job_id);
    }
    result
}

#[frb(sync)]
pub fn cancel_download(job_id: String) -> bool {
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

struct SearchJob {
    token: CancellationToken,
    started: bool,
}
fn searches() -> &'static Mutex<HashMap<String, SearchJob>> {
    static SEARCHES: OnceLock<Mutex<HashMap<String, SearchJob>>> = OnceLock::new();
    SEARCHES.get_or_init(|| Mutex::new(HashMap::new()))
}
#[frb(sync)]
pub fn register_search_job(job_id: String) -> Result<(), String> {
    if job_id.is_empty() || job_id.len() > 128 {
        return Err("invalid search job".into());
    }
    let mut active = searches().lock().map_err(|_| "search state unavailable")?;
    if active.len() >= 32 || active.contains_key(&job_id) {
        return Err("too many pending searches".into());
    }
    active.insert(
        job_id,
        SearchJob {
            token: CancellationToken::new(),
            started: false,
        },
    );
    Ok(())
}
pub async fn search_cancellable_json(request: String, job_id: String) -> Result<String, String> {
    let token = {
        let mut active = searches().lock().map_err(|_| "search state unavailable")?;
        let job = active.get_mut(&job_id).ok_or("unknown search job")?;
        if job.started {
            return Err("search job already started".into());
        }
        job.started = true;
        job.token.clone()
    };
    let result = async {
        if token.is_cancelled() {
            return Err("search cancelled".to_string());
        }
        if request.len() > 32768 {
            return Err("invalid search request".into());
        }
        let request: yasomi_engine::SearchRequest =
            serde_json::from_str(&request).map_err(|_| "invalid search request".to_string())?;
        static ENGINE: OnceLock<yasomi_engine::Engine> = OnceLock::new();
        let engine = match ENGINE.get() {
            Some(engine) => engine,
            None => {
                let engine = yasomi_engine::Engine::new().map_err(|e| e.to_string())?;
                let _ = ENGINE.set(engine);
                ENGINE.get().expect("engine initialized")
            }
        };
        let response = engine
            .search(request, token)
            .await
            .map_err(|e| e.to_string())?;
        serde_json::to_string(&response).map_err(|_| "invalid search response".to_string())
    }
    .await;
    if let Ok(mut active) = searches().lock() {
        active.remove(&job_id);
    }
    result
}
#[frb(sync)]
pub fn cancel_search(job_id: String) -> bool {
    if let Ok(active) = searches().lock() {
        if let Some(job) = active.get(&job_id) {
            job.token.cancel();
            return true;
        }
    }
    false
}
#[frb(init)]
pub fn init_app() {
    flutter_rust_bridge::setup_default_user_utils();
}

#[cfg(test)]
mod media_tests {
    use super::*;
    #[tokio::test(flavor = "current_thread")]
    async fn cancellation_before_worker_start_releases_search_without_parsing_or_network() {
        let job = "unit-delayed-search".to_string();
        register_search_job(job.clone()).unwrap();
        assert!(register_search_job(job.clone()).is_err());
        assert!(cancel_search(job.clone()));
        tokio::task::yield_now().await;
        let error =
            search_cancellable_json("invalid request must never be parsed".into(), job.clone())
                .await
                .unwrap_err();
        assert_eq!(error, "search cancelled");
        assert!(!cancel_search(job.clone()));
        assert!(!searches().lock().unwrap().contains_key(&job));
    }
    #[tokio::test(flavor = "current_thread")]
    async fn cancellation_before_worker_start_releases_download_without_parsing_or_network() {
        let job = "unit-delayed-download".to_string();
        register_download_job(job.clone()).unwrap();
        assert!(register_download_job(job.clone()).is_err());
        assert!(cancel_download(job.clone()));
        tokio::task::yield_now().await;
        let error = download_json(
            "invalid metadata must never be parsed".into(),
            String::new(),
            "unused.jpg".into(),
            job.clone(),
        )
        .await
        .unwrap_err();
        assert_eq!(error, "download cancelled");
        assert!(!cancel_download(job.clone()));
        assert!(!jobs().lock().unwrap().contains_key(&job));
    }
    #[tokio::test(flavor = "current_thread")]
    async fn cancellation_releases_registered_media_without_fetch() {
        let job = "unit-cancelled-preview".to_string();
        register_media_job(job.clone()).unwrap();
        assert!(register_media_job(job.clone()).is_err());
        assert!(cancel_media_job(job.clone()));
        let result = media_bytes(
            "openverse".into(),
            "https://example.com/image.jpg".into(),
            job.clone(),
        )
        .await;
        assert_eq!(result.unwrap_err(), "media request cancelled");
        assert!(!cancel_media_job(job.clone()));
        assert!(!media_jobs().lock().unwrap().contains_key(&job));
    }
    #[tokio::test(flavor = "current_thread")]
    async fn updates_reject_missing_publisher_trust_before_network() {
        assert!(check_updates_json("0.1.0".into(), false, String::new())
            .await
            .is_err());
    }
}
