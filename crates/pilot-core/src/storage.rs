//! OS-protected private storage for FTL Nav Pilot.
//!
//! - On Windows, sensitive secrets (Ed25519 device private keys, subscription URLs) are encrypted
//!   with Windows DPAPI (`CryptProtectData` / `CryptUnprotectData`, user-scoped) before writing.
//! - On Unix, files are written atomically with mode `0600` inside a `0700` directory.

use anyhow::{Context, Result, anyhow};
use base64::Engine as _;
use base64::engine::general_purpose::STANDARD;
use serde::{Deserialize, Serialize, de::DeserializeOwned};
use std::fs;
use std::path::{Path, PathBuf};
use uuid::Uuid;

#[derive(Clone, Debug)]
pub struct PrivateStore {
    root: PathBuf,
}

#[derive(Serialize, Deserialize)]
struct SealedEnvelope {
    scheme: String,
    payload_b64: String,
}

impl PrivateStore {
    pub fn open(root: PathBuf) -> Result<Self> {
        fs::create_dir_all(&root).with_context(|| format!("create Pilot data dir {:?}", root))?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            fs::set_permissions(&root, fs::Permissions::from_mode(0o700))?;
        }
        Ok(Self { root })
    }

    pub fn default_data_dir() -> PathBuf {
        if let Ok(custom) = std::env::var("FTLNAV_PILOT_DATA_DIR")
            && !custom.trim().is_empty()
        {
            return PathBuf::from(custom);
        }
        #[cfg(windows)]
        {
            if let Ok(local) = std::env::var("LOCALAPPDATA") {
                return PathBuf::from(local).join("FTLNavPilot");
            }
        }
        if let Ok(home) = std::env::var("HOME") {
            return PathBuf::from(home).join(".local/share/ftlnav-pilot");
        }
        std::env::temp_dir().join("ftlnav-pilot")
    }

    pub fn root(&self) -> &Path {
        &self.root
    }

    pub fn write_atomic(&self, rel_name: &str, bytes: &[u8]) -> Result<()> {
        let target = self.root.join(rel_name);
        if let Some(parent) = target.parent() {
            fs::create_dir_all(parent)?;
        }
        let tmp = target.with_extension(format!("tmp.{}", Uuid::new_v4()));
        fs::write(&tmp, bytes)?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            fs::set_permissions(&tmp, fs::Permissions::from_mode(0o600))?;
        }
        // Windows `fs::rename` fails if destination exists on older filesystems; remove-and-rename
        // or replace safely.
        #[cfg(windows)]
        {
            if target.exists() {
                let _ = fs::remove_file(&target);
            }
        }
        fs::rename(&tmp, &target).with_context(|| format!("atomic rename {:?}", target))?;
        Ok(())
    }

    pub fn read_json<T: DeserializeOwned>(&self, rel_name: &str) -> Result<Option<T>> {
        let path = self.root.join(rel_name);
        if !path.exists() {
            return Ok(None);
        }
        let bytes = fs::read(&path)?;
        let parsed = serde_json::from_slice(&bytes)?;
        Ok(Some(parsed))
    }

    pub fn write_json<T: Serialize>(&self, rel_name: &str, value: &T) -> Result<()> {
        let bytes = serde_json::to_vec_pretty(value)?;
        self.write_atomic(rel_name, &bytes)
    }

    pub fn seal_bytes(plaintext: &[u8]) -> Result<String> {
        #[cfg(windows)]
        {
            let encrypted = dpapi_protect(plaintext)?;
            let env = SealedEnvelope {
                scheme: "windows-dpapi-v1".to_string(),
                payload_b64: STANDARD.encode(encrypted),
            };
            Ok(serde_json::to_string(&env)?)
        }
        #[cfg(not(windows))]
        {
            let env = SealedEnvelope {
                scheme: "unix-0600-v1".to_string(),
                payload_b64: STANDARD.encode(plaintext),
            };
            Ok(serde_json::to_string(&env)?)
        }
    }

    pub fn unseal_bytes(sealed: &str) -> Result<Vec<u8>> {
        let env: SealedEnvelope = serde_json::from_str(sealed)?;
        let raw = STANDARD.decode(env.payload_b64.as_bytes())?;
        match env.scheme.as_str() {
            #[cfg(windows)]
            "windows-dpapi-v1" => dpapi_unprotect(&raw),
            #[cfg(not(windows))]
            "unix-0600-v1" => Ok(raw),
            other => Err(anyhow!("unsupported sealed storage scheme: {other}")),
        }
    }

    pub fn write_sealed(&self, rel_name: &str, plaintext: &[u8]) -> Result<()> {
        let sealed = Self::seal_bytes(plaintext)?;
        self.write_atomic(rel_name, sealed.as_bytes())
    }

    pub fn read_sealed(&self, rel_name: &str) -> Result<Option<Vec<u8>>> {
        let path = self.root.join(rel_name);
        if !path.exists() {
            return Ok(None);
        }
        let text = fs::read_to_string(&path)?;
        Ok(Some(Self::unseal_bytes(&text)?))
    }

    pub fn protection_backend() -> &'static str {
        #[cfg(windows)]
        {
            "windows-dpapi"
        }
        #[cfg(not(windows))]
        {
            "unix-0600"
        }
    }
}

#[cfg(windows)]
fn dpapi_protect(plaintext: &[u8]) -> Result<Vec<u8>> {
    use windows_sys::Win32::Foundation::LocalFree;
    use windows_sys::Win32::Security::Cryptography::{
        CRYPT_INTEGER_BLOB, CRYPTPROTECT_UI_FORBIDDEN, CryptProtectData,
    };

    let input = CRYPT_INTEGER_BLOB {
        cbData: u32::try_from(plaintext.len()).context("secret too large for DPAPI")?,
        pbData: plaintext.as_ptr() as *mut u8,
    };
    let mut output = CRYPT_INTEGER_BLOB {
        cbData: 0,
        pbData: std::ptr::null_mut(),
    };
    // SAFETY: `input` points to valid bytes for the duration of the call; `output` is freed with `LocalFree`.
    let ok = unsafe {
        CryptProtectData(
            &input,
            std::ptr::null(),
            std::ptr::null(),
            std::ptr::null_mut(),
            std::ptr::null(),
            CRYPTPROTECT_UI_FORBIDDEN,
            &mut output,
        )
    };
    if ok == 0 {
        return Err(anyhow!("Windows DPAPI CryptProtectData failed"));
    }
    let slice = unsafe { std::slice::from_raw_parts(output.pbData, output.cbData as usize) };
    let out = slice.to_vec();
    unsafe {
        LocalFree(output.pbData as _);
    }
    Ok(out)
}

#[cfg(windows)]
fn dpapi_unprotect(ciphertext: &[u8]) -> Result<Vec<u8>> {
    use windows_sys::Win32::Foundation::LocalFree;
    use windows_sys::Win32::Security::Cryptography::{
        CRYPT_INTEGER_BLOB, CRYPTPROTECT_UI_FORBIDDEN, CryptUnprotectData,
    };

    let input = CRYPT_INTEGER_BLOB {
        cbData: u32::try_from(ciphertext.len()).context("ciphertext too large for DPAPI")?,
        pbData: ciphertext.as_ptr() as *mut u8,
    };
    let mut output = CRYPT_INTEGER_BLOB {
        cbData: 0,
        pbData: std::ptr::null_mut(),
    };
    // SAFETY: `input` points to valid bytes; `output` is freed with `LocalFree`.
    let ok = unsafe {
        CryptUnprotectData(
            &input,
            std::ptr::null_mut(),
            std::ptr::null(),
            std::ptr::null_mut(),
            std::ptr::null(),
            CRYPTPROTECT_UI_FORBIDDEN,
            &mut output,
        )
    };
    if ok == 0 {
        return Err(anyhow!("Windows DPAPI CryptUnprotectData failed"));
    }
    let slice = unsafe { std::slice::from_raw_parts(output.pbData, output.cbData as usize) };
    let out = slice.to_vec();
    unsafe {
        LocalFree(output.pbData as _);
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sealed_roundtrip_protects_secrets() {
        let dir = std::env::temp_dir().join(format!("pilot-store-{}", Uuid::new_v4()));
        let store = PrivateStore::open(dir.clone()).unwrap();
        let secret = b"ed25519-private-key-material-009b";
        store.write_sealed("device.key", secret).unwrap();
        let raw_disk = fs::read_to_string(dir.join("device.key")).unwrap();
        #[cfg(windows)]
        assert!(!raw_disk.contains("ed25519-private-key-material"));
        let recovered = store.read_sealed("device.key").unwrap().unwrap();
        assert_eq!(recovered, secret);
        let _ = fs::remove_dir_all(&dir);
    }
}
