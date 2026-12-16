use flutter_rust_bridge::frb;
use std::{
    collections::HashMap,
    sync::{Mutex, OnceLock},
};
use yasomi_engine::CancellationToken;

/// Pure URL/IDNA normalization for external navigation; performs no DNS or I/O.
#[frb(sync)]
pub fn canonical_public_https(value: String) -> Option<String> {
    if value.len() > 16 * 1024 {
        return None;
    }
    let url = yasomi_engine::network::public_https(&value).ok()?;
    let host = url.host_str()?;
    if host.contains(':') || host.parse::<std::net::IpAddr>().is_ok() {
        return None;
    }
    Some(url.to_string())
}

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

struct MediaJob {
    token: CancellationToken,
    started: bool,
}
fn media_jobs() -> &'static Mutex<HashMap<String, MediaJob>> {
    static JOBS: OnceLock<Mutex<HashMap<String, MediaJob>>> = OnceLock::new();
    JOBS.get_or_init(|| Mutex::new(HashMap::new()))
}
fn media_slots() -> &'static tokio::sync::Semaphore {
    static SLOTS: OnceLock<tokio::sync::Semaphore> = OnceLock::new();
    SLOTS.get_or_init(|| tokio::sync::Semaphore::new(4))
}
fn start_media_job(job_id: &str) -> Result<CancellationToken, String> {
    let mut jobs = media_jobs().lock().map_err(|_| "media state unavailable")?;
    let job = jobs.get_mut(job_id).ok_or("unknown media job")?;
    if job.started {
        return Err("media job already started".into());
    }
    job.started = true;
    Ok(job.token.clone())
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
    jobs.insert(
        job_id,
        MediaJob {
            token: CancellationToken::new(),
            started: false,
        },
    );
    Ok(())
}

#[frb(sync)]
pub fn cancel_media_job(job_id: String) -> bool {
    if let Ok(jobs) = media_jobs().lock() {
        if let Some(job) = jobs.get(&job_id) {
            job.token.cancel();
            return true;
        }
    }
    false
}

#[frb(sync)]
pub fn discard_unstarted_media_job(job_id: String) -> bool {
    if let Ok(mut jobs) = media_jobs().lock() {
        if jobs.get(&job_id).is_some_and(|job| !job.started) {
            if let Some(job) = jobs.remove(&job_id) {
                job.token.cancel();
                return true;
            }
        }
    }
    false
}

pub async fn media_bytes(provider: String, url: String, job_id: String) -> Result<Vec<u8>, String> {
    let token = start_media_job(&job_id)?;
    let result = tokio::select! {
        biased;
        _ = token.cancelled() => Err("media request cancelled".into()),
        value = async {
            let _slot = media_slots()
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

/// Ephemeral account imagery never enters the public thumbnail cache or disk.
pub async fn pinterest_media_bytes(url: String, job_id: String) -> Result<Vec<u8>, String> {
    let token = start_media_job(&job_id)?;
    let result = tokio::select! {
        biased;
        _ = token.cancelled() => Err("account media cancelled".into()),
        value = async {
            let parsed = yasomi_engine::network::public_https(&url).map_err(|_| "invalid account image URL")?;
            let host = parsed.host_str().ok_or("missing account image host")?;
            if host != "pinimg.com" && !host.ends_with(".pinimg.com") {
                return Err("account images require the Pinterest image host".to_string());
            }
            let _slot = media_slots().acquire().await.map_err(|_| "media workers unavailable")?;
            yasomi_engine::network::media_bytes(&url, 12 * 1024 * 1024, &token)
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
    tokio::task::spawn_blocking(move || present_with_preview_samples(request))
        .await
        .map_err(|_| "presentation worker stopped")?
}

// Convert bounded samples from already displayed thumbnails using the shared
// Engine fingerprint and rights validation. The FRB signature stays stable.
fn present_with_preview_samples(request: String) -> Result<String, String> {
    if !request.contains("\"preview_samples\"") {
        return yasomi_engine::api::present_results_json(request);
    }
    if request.len() > 8 * 1024 * 1024 {
        return Err("presentation request too large".into());
    }
    let mut request: serde_json::Value =
        serde_json::from_str(&request).map_err(|_| "invalid presentation request")?;
    if let Some(samples) = request.as_object_mut().and_then(|r| r.remove("preview_samples")) {
        #[derive(serde::Deserialize)]
        struct Sample {
            width: u32,
            height: u32,
            rgba: Vec<u8>,
        }
        let samples: HashMap<String, Sample> =
            serde_json::from_value(samples).map_err(|_| "invalid preview samples")?;
        if samples.len() > 96 {
            return Err("preview sample budget exceeded".into());
        }
        let mut evidence = serde_json::Map::new();
        for result in request["results"].as_array().into_iter().flatten() {
            let Some(provider) = result["provider"].as_str() else { continue };
            let Some(id) = result["id"].as_str() else { continue };
            let key = format!("{provider}:{id}");
            let Some(sample) = samples.get(&key) else { continue };
            if !(1..=520).contains(&sample.width)
                || !(1..=520).contains(&sample.height)
                || sample.rgba.len() != 288
            {
                continue;
            }
            let media: yasomi_engine::Media =
                serde_json::from_value(result.clone()).map_err(|_| "invalid sampled result")?;
            if media.media_type != "image" || media.preview_url.is_none()
                || media.preview_url == media.original_url
            {
                continue;
            }
            if let Ok(mut fingerprint) = yasomi_engine::results::fingerprint(&media, 9, 8, &sample.rgba) {
                fingerprint.aspect_milli = sample.width * 1000 / sample.height;
                evidence.insert(key, serde_json::json!({"fingerprint": fingerprint}));
            }
        }
        request["visual_matching"] = serde_json::Value::Bool(true);
        request["evidence"] = serde_json::Value::Object(evidence);
    }
    yasomi_engine::api::present_results_json(request.to_string())
}

#[cfg(test)]
mod preview_matching_tests {
    use super::*;

    #[test]
    fn preview_samples_group_similar_images_and_preserve_credits() {
        let mut samples = serde_json::Map::new();
        let mut results = Vec::new();
        for (provider, id, rgb, license) in [
            ("openverse", "one", [180, 20, 20, 255], "cc0"),
            ("wikimedia", "two", [180, 20, 20, 255], "cc0"),
            ("artic", "three", [184, 20, 20, 255], "cc0"),
            ("met", "different", [20, 20, 180, 255], "cc0"),
            ("met", "restricted", [180, 20, 20, 255], "all rights reserved"),
            ("pinterest", "excluded", [180, 20, 20, 255], "cc0"),
        ] {
            let mut media = yasomi_engine::Media::empty(
                provider, id.into(), id.into(), format!("https://example.org/{id}"),
            );
            media.media_type = "image".into();
            media.preview_url = Some(format!("https://example.org/{id}-preview.png"));
            media.original_url = Some(format!("https://example.org/{id}-full.png"));
            media.license = Some(license.into());
            media.attribution = Some(format!("Credit for {id}"));
            samples.insert(
                yasomi_engine::results::media_key(&media),
                serde_json::json!({"width": 200, "height": 100, "rgba": rgb.repeat(72)}),
            );
            results.push(media);
        }
        let groups: serde_json::Value = serde_json::from_str(
            &present_with_preview_samples(serde_json::json!({
                "results": results, "query": "", "ordering": "balanced",
                "preview_samples": samples,
            }).to_string()).unwrap(),
        ).unwrap();
        let groups = groups.as_array().unwrap();
        assert_eq!(groups.len(), 4);
        let matching = groups.iter().find(|group| group["visually_similar"] == true).unwrap();
        let credits: std::collections::BTreeSet<_> = matching["sources"].as_array().unwrap()
            .iter().map(|source| source["attribution"].as_str().unwrap()).collect();
        assert_eq!(credits, ["Credit for one", "Credit for three", "Credit for two"].into_iter().collect());
    }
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
    #[test]
    fn browser_idna_normalization_preserves_domains_and_rejects_numeric_aliases() {
        let idn = canonical_public_https("https://bücher.example/艺术".into()).unwrap();
        assert!(idn.starts_with("https://xn--bcher-kva.example/"));
        for host in [
            "127.1",
            "0177.1",
            "0x7f.1",
            "2130706433",
            "１２７.１",
            "１２７。１",
            "①②⑦.①",
            "𝟙𝟚𝟟.𝟙",
            "%31%32%37.1",
            "8.8.8.8",
        ] {
            assert!(
                canonical_public_https(format!("https://{host}/")).is_none(),
                "{host}"
            );
        }
        assert!(
            canonical_public_https(format!("https://example.org/{}", "x".repeat(16 * 1024)))
                .is_none()
        );
    }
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
    #[tokio::test(flavor = "current_thread")]
    async fn private_image_rejections_and_prestart_cancellation_release_jobs() {
        for (index, url) in [
            "https://example.org/private.jpg",
            "http://i.pinimg.com/image.jpg",
            "https://i.pinimg.com:444/image.jpg",
        ]
        .into_iter()
        .enumerate()
        {
            let job = format!("private-reject-{index}");
            register_media_job(job.clone()).unwrap();
            assert!(pinterest_media_bytes(url.into(), job.clone())
                .await
                .is_err());
            assert!(!cancel_media_job(job));
        }
        let job = "private-before-start".to_string();
        register_media_job(job.clone()).unwrap();
        assert!(cancel_media_job(job.clone()));
        assert_eq!(
            pinterest_media_bytes("https://i.pinimg.com/image.jpg".into(), job.clone())
                .await
                .unwrap_err(),
            "account media cancelled"
        );
        assert!(!cancel_media_job(job));
    }
    #[test]
    fn one_registered_preview_cannot_be_consumed_by_two_workers() {
        let job = "media-single-owner".to_string();
        register_media_job(job.clone()).unwrap();
        let token = start_media_job(&job).unwrap();
        assert!(start_media_job(&job).is_err());
        assert!(!discard_unstarted_media_job(job.clone()));
        assert!(cancel_media_job(job.clone()));
        assert!(token.is_cancelled());
        media_jobs().lock().unwrap().remove(&job);
        let job = "media-vault-preflight-abort".to_string();
        register_media_job(job.clone()).unwrap();
        assert!(discard_unstarted_media_job(job.clone()));
        assert!(!cancel_media_job(job));
    }
}
