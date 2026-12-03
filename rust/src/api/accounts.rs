use serde::{Deserialize, Serialize};
use std::{
    collections::HashMap,
    sync::{Arc, Mutex, OnceLock},
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};
use yasomi_engine::{
    accounts::{AccountProfile, ConnectTransaction, PinterestClient, TokenSet},
    CancellationToken,
};

pub async fn vault_read(account: String) -> Result<Option<String>, String> {
    #[cfg(any(target_os = "windows", target_os = "linux", target_os = "macos"))]
    {
        tokio::task::spawn_blocking(move || {
            yasomi_engine::auth::CredentialVault::get("pinterest-flutter", &account)
        })
        .await
        .map_err(|_| "credential worker stopped")?
        .map(Some)
        .map_err(|_| "secure credential unavailable".into())
    }
    #[cfg(not(any(target_os = "windows", target_os = "linux", target_os = "macos")))]
    {
        let _ = account;
        Err("use the Android secure storage adapter".into())
    }
}
pub async fn vault_write(account: String, secret: String) -> Result<(), String> {
    #[cfg(any(target_os = "windows", target_os = "linux", target_os = "macos"))]
    {
        tokio::task::spawn_blocking(move || {
            yasomi_engine::auth::CredentialVault::set("pinterest-flutter", &account, &secret)
        })
        .await
        .map_err(|_| "credential worker stopped")?
        .map_err(|_| "secure credential write failed".into())
    }
    #[cfg(not(any(target_os = "windows", target_os = "linux", target_os = "macos")))]
    {
        let _ = (account, secret);
        Err("use the Android secure storage adapter".into())
    }
}
pub async fn vault_delete(account: String) -> Result<(), String> {
    #[cfg(any(target_os = "windows", target_os = "linux", target_os = "macos"))]
    {
        tokio::task::spawn_blocking(move || {
            yasomi_engine::auth::CredentialVault::remove("pinterest-flutter", &account)
        })
        .await
        .map_err(|_| "credential worker stopped")?
        .map_err(|_| "secure credential removal failed".into())
    }
    #[cfg(not(any(target_os = "windows", target_os = "linux", target_os = "macos")))]
    {
        let _ = account;
        Err("use the Android secure storage adapter".into())
    }
}

type Transactions = Mutex<HashMap<String, (Instant, Arc<ConnectTransaction>)>>;
fn transactions() -> &'static Transactions {
    static TRANSACTIONS: OnceLock<Transactions> = OnceLock::new();
    TRANSACTIONS.get_or_init(|| Mutex::new(HashMap::new()))
}
fn now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs()
}

#[derive(Serialize, Deserialize)]
struct Session {
    tokens: TokenSet,
    expires_at: u64,
    service: String,
    profile: AccountProfile,
}

pub async fn pinterest_begin(service: String) -> Result<String, String> {
    let (transaction, authorization_url) =
        ConnectTransaction::start(&service, &CancellationToken::new())
            .await
            .map_err(|e| e.to_string())?;
    let key = yasomi_engine::accounts::random_secret();
    {
        let mut transactions = transactions()
            .lock()
            .map_err(|_| "account state unavailable")?;
        transactions.retain(|_, (created, _)| created.elapsed() < Duration::from_secs(600));
        if transactions.len() >= 4 {
            return Err("too many pending account connections".into());
        }
        transactions.insert(key.clone(), (Instant::now(), Arc::new(transaction)));
    }
    Ok(serde_json::json!({"transaction":key,"authorization_url":authorization_url}).to_string())
}

/// Returns secrets only to the client secure-storage adapter; never display/log.
pub async fn pinterest_poll(transaction: String) -> Result<Option<String>, String> {
    let pending = {
        let transactions = transactions()
            .lock()
            .map_err(|_| "account state unavailable")?;
        let (created, pending) = transactions.get(&transaction).ok_or("connection expired")?;
        if created.elapsed() >= Duration::from_secs(600) {
            return Err("connection expired".into());
        }
        pending.clone()
    };
    let Some(tokens) = pending
        .poll(&CancellationToken::new())
        .await
        .map_err(|e| e.to_string())?
    else {
        return Ok(None);
    };
    let expires_at = now().saturating_add(tokens.expires_in);
    // Validate the connected identity before persisting a token session.
    let client = PinterestClient::new(tokens.clone()).map_err(|e| e.to_string())?;
    let profile = client
        .profile(&CancellationToken::new())
        .await
        .map_err(|e| e.to_string())?;
    let session = Session {
        tokens,
        expires_at,
        service: pending.service().into(),
        profile,
    };
    let encoded = serde_json::to_string(&session)
        .map_err(|_| "could not serialize secure account session")?;
    if let Ok(mut transactions) = transactions().lock() {
        transactions.remove(&transaction);
    }
    Ok(Some(encoded))
}

pub async fn pinterest_cancel(transaction: String) -> bool {
    transactions()
        .lock()
        .map(|mut t| t.remove(&transaction).is_some())
        .unwrap_or(false)
}

pub async fn pinterest_page(
    session: String,
    kind: String,
    board: Option<String>,
    bookmark: Option<String>,
) -> Result<String, String> {
    if session.len() > 131_072 || !matches!(kind.as_str(), "boards" | "pins") {
        return Err("invalid account request".into());
    }
    let mut saved: Session =
        serde_json::from_str(&session).map_err(|_| "invalid account session")?;
    saved
        .tokens
        .validate()
        .map_err(|_| "invalid saved authorization")?;
    if saved.expires_at <= now().saturating_add(60) {
        saved.tokens = yasomi_engine::accounts::refresh_tokens(
            &saved.service,
            saved.tokens,
            &CancellationToken::new(),
        )
        .await
        .map_err(|e| e.to_string())?;
        saved.expires_at = now().saturating_add(saved.tokens.expires_in);
    }
    let encoded = serde_json::to_string(&saved).map_err(|_| "invalid account session")?;
    let client = PinterestClient::new(saved.tokens).map_err(|e| e.to_string())?;
    let page = match kind.as_str() {
        "boards" => {
            client
                .boards(bookmark.as_deref(), &CancellationToken::new())
                .await
        }
        "pins" => {
            client
                .pins(
                    board.as_deref(),
                    bookmark.as_deref(),
                    &CancellationToken::new(),
                )
                .await
        }
        _ => return Err("unsupported account operation".into()),
    }
    .map_err(|e| e.to_string())?;
    Ok(serde_json::json!({"session":encoded,"page":page}).to_string())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[tokio::test]
    async fn rejects_local_authentication_service_before_network() {
        assert!(pinterest_begin("http://127.0.0.1/".into()).await.is_err());
    }
    #[tokio::test]
    async fn invalid_account_operations_do_not_expose_session_input() {
        let error = pinterest_page("private-session-data".into(), "write".into(), None, None)
            .await
            .unwrap_err();
        assert!(!error.contains("private-session-data"));
    }
    #[cfg(any(target_os = "windows", target_os = "linux", target_os = "macos"))]
    #[tokio::test]
    async fn rejects_invalid_credential_namespace_without_plaintext_fallback() {
        let error = vault_write("../wrong-account".into(), "never-print-this".into())
            .await
            .unwrap_err();
        assert_eq!(error, "secure credential write failed");
    }
}
