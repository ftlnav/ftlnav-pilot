//! Built-in update checker & SHA-256 release asset verifier (`009-PKG`).

use crate::pairing::now_unix;
use anyhow::{Context, Result};
use reqwest::Client;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::path::Path;
use std::time::Duration;

pub const DEFAULT_RELEASES_API_URL: &str =
    "https://api.github.com/repos/ftlnav/ftlnav-pilot/releases";

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct UpdateCheckResult {
    pub current_version: String,
    pub latest_version: Option<String>,
    pub update_available: bool,
    pub release_url: Option<String>,
    pub release_notes: Option<String>,
    pub published_at: Option<String>,
    pub platform_asset_name: Option<String>,
    pub platform_asset_url: Option<String>,
    pub sha256_sums_url: Option<String>,
    pub checked_at: i64,
    pub error: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
struct ParsedSemver {
    major: u64,
    minor: u64,
    patch: u64,
    prerelease: Option<(String, u64)>,
}

fn parse_semver(raw: &str) -> Option<ParsedSemver> {
    let trimmed = raw.trim().trim_start_matches('v').trim_start_matches('V');
    let (core, pre) = match trimmed.split_once('-') {
        Some((c, p)) => (c, Some(p)),
        None => (trimmed, None),
    };
    let mut parts = core.split('.');
    let major = parts.next()?.parse::<u64>().ok()?;
    let minor = parts.next()?.parse::<u64>().ok()?;
    let patch = parts.next()?.parse::<u64>().ok()?;
    let prerelease = pre.map(|p| {
        if let Some((tag, num_str)) = p.rsplit_once('.') {
            (tag.to_ascii_lowercase(), num_str.parse::<u64>().unwrap_or(0))
        } else {
            (p.to_ascii_lowercase(), 0)
        }
    });
    Some(ParsedSemver {
        major,
        minor,
        patch,
        prerelease,
    })
}

pub fn is_newer_version(current: &str, candidate: &str) -> bool {
    let (Some(cur), Some(cand)) = (parse_semver(current), parse_semver(candidate)) else {
        return false;
    };
    if (cand.major, cand.minor, cand.patch) != (cur.major, cur.minor, cur.patch) {
        return (cand.major, cand.minor, cand.patch) > (cur.major, cur.minor, cur.patch);
    }
    match (&cur.prerelease, &cand.prerelease) {
        (Some(_), None) => true,  // stable > prerelease
        (None, Some(_)) => false, // prerelease < stable
        (None, None) => false,
        (Some((ct, cn)), Some((nt, nn))) => {
            if ct != nt {
                nt > ct
            } else {
                nn > cn
            }
        }
    }
}

pub fn verify_file_sha256(path: &Path, expected_hex: &str) -> Result<bool> {
    let bytes = std::fs::read(path).with_context(|| format!("read {}", path.display()))?;
    let actual = hex::encode(Sha256::digest(&bytes));
    Ok(actual.eq_ignore_ascii_case(expected_hex.trim()))
}

pub async fn check_for_updates(
    current_version: &str,
    custom_url: Option<&str>,
    proxy_port: Option<u16>,
) -> UpdateCheckResult {
    let checked_at = now_unix();
    let url = custom_url
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .unwrap_or(DEFAULT_RELEASES_API_URL);

    let mut builder = Client::builder()
        .timeout(Duration::from_secs(10))
        .user_agent(format!("FTLNavPilot/{current_version}"))
        .use_rustls_tls();
    if let Some(port) = proxy_port {
        if let Ok(p) = reqwest::Proxy::all(format!("http://127.0.0.1:{port}")) {
            builder = builder.proxy(p);
        }
    } else {
        builder = builder.no_proxy();
    }

    let client = match builder.build() {
        Ok(c) => c,
        Err(e) => {
            return UpdateCheckResult {
                current_version: current_version.to_string(),
                latest_version: None,
                update_available: false,
                release_url: None,
                release_notes: None,
                published_at: None,
                platform_asset_name: None,
                platform_asset_url: None,
                sha256_sums_url: None,
                checked_at,
                error: Some(format!("HTTP client error: {e}")),
            };
        }
    };

    let resp = match client.get(url).send().await {
        Ok(r) => r,
        Err(e) => {
            return UpdateCheckResult {
                current_version: current_version.to_string(),
                latest_version: None,
                update_available: false,
                release_url: None,
                release_notes: None,
                published_at: None,
                platform_asset_name: None,
                platform_asset_url: None,
                sha256_sums_url: None,
                checked_at,
                error: Some(format!("Release feed unreachable: {e}")),
            };
        }
    };

    if !resp.status().is_success() {
        return UpdateCheckResult {
            current_version: current_version.to_string(),
            latest_version: None,
            update_available: false,
            release_url: None,
            release_notes: None,
            published_at: None,
            platform_asset_name: None,
            platform_asset_url: None,
            sha256_sums_url: None,
            checked_at,
            error: Some(format!("Release API returned HTTP {}", resp.status().as_u16())),
        };
    }

    let val: serde_json::Value = match resp.json().await {
        Ok(v) => v,
        Err(e) => {
            return UpdateCheckResult {
                current_version: current_version.to_string(),
                latest_version: None,
                update_available: false,
                release_url: None,
                release_notes: None,
                published_at: None,
                platform_asset_name: None,
                platform_asset_url: None,
                sha256_sums_url: None,
                checked_at,
                error: Some(format!("Invalid release JSON: {e}")),
            };
        }
    };

    let release = if let Some(arr) = val.as_array() {
        arr.iter()
            .find(|r| r.get("draft").and_then(|v| v.as_bool()) != Some(true))
            .cloned()
    } else if val.is_object() {
        Some(val)
    } else {
        None
    };

    let Some(rel) = release else {
        return UpdateCheckResult {
            current_version: current_version.to_string(),
            latest_version: Some(current_version.to_string()),
            update_available: false,
            release_url: Some("https://github.com/ftlnav/ftlnav-pilot/releases".into()),
            release_notes: Some("No public releases published yet (internal candidate channel).".into()),
            published_at: None,
            platform_asset_name: None,
            platform_asset_url: None,
            sha256_sums_url: None,
            checked_at,
            error: None,
        };
    };

    let tag = rel
        .get("tag_name")
        .and_then(|v| v.as_str())
        .unwrap_or_default()
        .trim_start_matches('v')
        .to_string();
    let update_available = is_newer_version(current_version, &tag);
    let assets = rel
        .get("assets")
        .and_then(|v| v.as_array())
        .cloned()
        .unwrap_or_default();

    let platform_match = |name: &str| -> bool {
        let lower = name.to_ascii_lowercase();
        #[cfg(target_os = "windows")]
        {
            lower.contains("windows") && (lower.ends_with("-setup.exe") || lower.ends_with(".zip"))
        }
        #[cfg(target_os = "android")]
        {
            lower.ends_with(".apk")
        }
        #[cfg(not(any(target_os = "windows", target_os = "android")))]
        {
            lower.contains("linux")
        }
    };

    let mut asset_name = None;
    let mut asset_url = None;
    let mut sums_url = None;
    for a in &assets {
        let n = a.get("name").and_then(|v| v.as_str()).unwrap_or_default();
        let u = a
            .get("browser_download_url")
            .and_then(|v| v.as_str())
            .unwrap_or_default();
        if n.to_ascii_lowercase().contains("sha256") {
            sums_url = Some(u.to_string());
        } else if asset_name.is_none() && platform_match(n) {
            asset_name = Some(n.to_string());
            asset_url = Some(u.to_string());
        }
    }

    UpdateCheckResult {
        current_version: current_version.to_string(),
        latest_version: if tag.is_empty() { None } else { Some(tag) },
        update_available,
        release_url: rel
            .get("html_url")
            .and_then(|v| v.as_str())
            .map(ToOwned::to_owned),
        release_notes: rel
            .get("body")
            .and_then(|v| v.as_str())
            .map(|s| s.chars().take(600).collect()),
        published_at: rel
            .get("published_at")
            .and_then(|v| v.as_str())
            .map(ToOwned::to_owned),
        platform_asset_name: asset_name,
        platform_asset_url: asset_url,
        sha256_sums_url: sums_url,
        checked_at,
        error: None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn semver_ordering_handles_alpha_beta_and_stable() {
        assert!(is_newer_version("0.2.0-alpha.5", "0.3.0-beta.1"));
        assert!(is_newer_version("0.3.0-beta.1", "0.3.0-beta.2"));
        assert!(is_newer_version("0.3.0-beta.1", "0.3.0"));
        assert!(!is_newer_version("0.3.0", "0.3.0-beta.9"));
        assert!(!is_newer_version("0.3.0-beta.1", "0.3.0-beta.1"));
    }
}
