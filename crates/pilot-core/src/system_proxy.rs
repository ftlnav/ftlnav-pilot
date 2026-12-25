//! Guarded OS system proxy helper with snapshot-and-restore semantics.
//!
//! Safety invariant:
//! - Never modifies host system proxy when `FTLNAV_PILOT_DISABLE_SYSTEM_PROXY=1` (or in automated tests).
//! - Snapshots prior HKCU Internet Settings before enabling loopback HTTP proxy, and restores
//!   exact prior values on `disable()` or `Drop`.

use anyhow::Result;
use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct SystemProxySnapshot {
    pub enable: u32,
    pub server: String,
    pub bypass: String,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct SystemProxyStatus {
    pub enabled_by_pilot: bool,
    pub guarded_disabled: bool,
    pub active_endpoint: Option<String>,
    pub prior_snapshot: Option<SystemProxySnapshot>,
}

pub struct SystemProxyGuard {
    status: SystemProxyStatus,
}

impl Default for SystemProxyGuard {
    fn default() -> Self {
        Self::new()
    }
}

impl SystemProxyGuard {
    pub fn new() -> Self {
        Self {
            status: SystemProxyStatus {
                enabled_by_pilot: false,
                guarded_disabled: Self::is_guard_disabled(),
                active_endpoint: None,
                prior_snapshot: None,
            },
        }
    }

    pub fn is_guard_disabled() -> bool {
        if cfg!(test) {
            return true;
        }
        std::env::var("FTLNAV_PILOT_DISABLE_SYSTEM_PROXY")
            .ok()
            .is_some_and(|v| v == "1" || v.eq_ignore_ascii_case("true"))
    }

    pub fn status(&self) -> SystemProxyStatus {
        self.status.clone()
    }

    pub fn enable(&mut self, loopback_port: u16) -> Result<SystemProxyStatus> {
        self.status.guarded_disabled = Self::is_guard_disabled();
        let endpoint = format!("127.0.0.1:{loopback_port}");
        if self.status.guarded_disabled {
            // Safe dry-run in guarded/test environments: never mutate host registry.
            self.status.enabled_by_pilot = false;
            self.status.active_endpoint = Some(endpoint);
            return Ok(self.status.clone());
        }
        #[cfg(windows)]
        {
            if self.status.prior_snapshot.is_none() {
                self.status.prior_snapshot = Some(read_wininet_snapshot()?);
            }
            write_wininet_proxy(
                1,
                &endpoint,
                "localhost;127.*;10.*;172.16.*;192.168.*;<local>",
            )?;
        }
        self.status.enabled_by_pilot = true;
        self.status.active_endpoint = Some(endpoint);
        Ok(self.status.clone())
    }

    pub fn disable_and_restore(&mut self) -> Result<SystemProxyStatus> {
        if self.status.enabled_by_pilot && !Self::is_guard_disabled() {
            #[cfg(windows)]
            {
                if let Some(snap) = self.status.prior_snapshot.take() {
                    let _ = write_wininet_proxy(snap.enable, &snap.server, &snap.bypass);
                } else {
                    let _ = write_wininet_proxy(0, "", "");
                }
            }
        }
        self.status.enabled_by_pilot = false;
        self.status.active_endpoint = None;
        Ok(self.status.clone())
    }
}

impl Drop for SystemProxyGuard {
    fn drop(&mut self) {
        let _ = self.disable_and_restore();
    }
}

#[cfg(windows)]
fn read_wininet_snapshot() -> Result<SystemProxySnapshot> {
    use windows_sys::Win32::System::Registry::{
        HKEY, HKEY_CURRENT_USER, KEY_READ, REG_DWORD, REG_SZ, RegCloseKey, RegOpenKeyExW,
    };

    let subkey = wide("Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings");
    let mut hkey: HKEY = std::ptr::null_mut();
    let status =
        unsafe { RegOpenKeyExW(HKEY_CURRENT_USER, subkey.as_ptr(), 0, KEY_READ, &mut hkey) };
    if status != 0 {
        return Ok(SystemProxySnapshot::default());
    }

    let enable = read_reg_dword(hkey, "ProxyEnable", REG_DWORD).unwrap_or(0);
    let server = read_reg_sz(hkey, "ProxyServer", REG_SZ).unwrap_or_default();
    let bypass = read_reg_sz(hkey, "ProxyOverride", REG_SZ).unwrap_or_default();
    unsafe {
        RegCloseKey(hkey);
    }
    Ok(SystemProxySnapshot {
        enable,
        server,
        bypass,
    })
}

#[cfg(windows)]
fn write_wininet_proxy(enable: u32, server: &str, bypass: &str) -> Result<()> {
    use anyhow::anyhow;
    use windows_sys::Win32::Networking::WinInet::{
        INTERNET_OPTION_REFRESH, INTERNET_OPTION_SETTINGS_CHANGED, InternetSetOptionW,
    };
    use windows_sys::Win32::System::Registry::{
        HKEY, HKEY_CURRENT_USER, KEY_WRITE, REG_DWORD, REG_SZ, RegCloseKey, RegOpenKeyExW,
        RegSetValueExW,
    };

    let subkey = wide("Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings");
    let mut hkey: HKEY = std::ptr::null_mut();
    let status =
        unsafe { RegOpenKeyExW(HKEY_CURRENT_USER, subkey.as_ptr(), 0, KEY_WRITE, &mut hkey) };
    if status != 0 {
        return Err(anyhow!("RegOpenKeyExW Internet Settings failed: {status}"));
    }

    let enable_name = wide("ProxyEnable");
    let enable_bytes = enable.to_le_bytes();
    unsafe {
        RegSetValueExW(
            hkey,
            enable_name.as_ptr(),
            0,
            REG_DWORD,
            enable_bytes.as_ptr(),
            enable_bytes.len() as u32,
        );
    }

    let server_name = wide("ProxyServer");
    let server_w = wide(server);
    unsafe {
        RegSetValueExW(
            hkey,
            server_name.as_ptr(),
            0,
            REG_SZ,
            server_w.as_ptr() as *const u8,
            (server_w.len() * 2) as u32,
        );
    }

    let bypass_name = wide("ProxyOverride");
    let bypass_w = wide(bypass);
    unsafe {
        RegSetValueExW(
            hkey,
            bypass_name.as_ptr(),
            0,
            REG_SZ,
            bypass_w.as_ptr() as *const u8,
            (bypass_w.len() * 2) as u32,
        );
        RegCloseKey(hkey);
        InternetSetOptionW(
            std::ptr::null_mut(),
            INTERNET_OPTION_SETTINGS_CHANGED,
            std::ptr::null_mut(),
            0,
        );
        InternetSetOptionW(
            std::ptr::null_mut(),
            INTERNET_OPTION_REFRESH,
            std::ptr::null_mut(),
            0,
        );
    }
    Ok(())
}

#[cfg(windows)]
fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain(std::iter::once(0)).collect()
}

#[cfg(windows)]
fn read_reg_dword(
    hkey: windows_sys::Win32::System::Registry::HKEY,
    name: &str,
    expected: u32,
) -> Option<u32> {
    use windows_sys::Win32::System::Registry::RegQueryValueExW;
    let wname = wide(name);
    let mut ty: u32 = 0;
    let mut val: u32 = 0;
    let mut len: u32 = 4;
    let rc = unsafe {
        RegQueryValueExW(
            hkey,
            wname.as_ptr(),
            std::ptr::null_mut(),
            &mut ty,
            &mut val as *mut u32 as *mut u8,
            &mut len,
        )
    };
    if rc == 0 && ty == expected {
        Some(val)
    } else {
        None
    }
}

#[cfg(windows)]
fn read_reg_sz(
    hkey: windows_sys::Win32::System::Registry::HKEY,
    name: &str,
    expected: u32,
) -> Option<String> {
    use windows_sys::Win32::System::Registry::RegQueryValueExW;
    let wname = wide(name);
    let mut ty: u32 = 0;
    let mut len: u32 = 0;
    let rc = unsafe {
        RegQueryValueExW(
            hkey,
            wname.as_ptr(),
            std::ptr::null_mut(),
            &mut ty,
            std::ptr::null_mut(),
            &mut len,
        )
    };
    if rc != 0 || ty != expected || len == 0 {
        return None;
    }
    let mut buf = vec![0u16; (len as usize).div_ceil(2)];
    let rc2 = unsafe {
        RegQueryValueExW(
            hkey,
            wname.as_ptr(),
            std::ptr::null_mut(),
            &mut ty,
            buf.as_mut_ptr() as *mut u8,
            &mut len,
        )
    };
    if rc2 != 0 {
        return None;
    }
    while buf.last() == Some(&0) {
        buf.pop();
    }
    Some(String::from_utf16_lossy(&buf))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn guard_never_mutates_host_in_test_mode() {
        let mut guard = SystemProxyGuard::new();
        assert!(SystemProxyGuard::is_guard_disabled());
        let st = guard.enable(17890).unwrap();
        assert!(st.guarded_disabled);
        assert!(!st.enabled_by_pilot);
        assert_eq!(st.active_endpoint.as_deref(), Some("127.0.0.1:17890"));
        let st2 = guard.disable_and_restore().unwrap();
        assert!(!st2.enabled_by_pilot);
        assert!(st2.active_endpoint.is_none());
    }
}
