//! 009-C UniFFI / JNI-ready mobile & cross-platform facade (`PilotCoreFacade`).
//!
//! Exposes a clean JSON-command + JSON-snapshot boundary with explicit `tun_fd` injection
//! hook for future Android `VpnService` (009-C) without coupling to Tauri or desktop APIs.

use crate::PilotCore;
use anyhow::Result;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::path::PathBuf;
use uuid::Uuid;

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(tag = "command", rename_all = "snake_case")]
pub enum FacadeCommand {
    Overview,
    ListProxies,
    SelectProxy { group: String, target: String },
    SetRoutingMode { mode: String },
    StartEngine,
    StopEngine,
    SyncProfile { profile_id: Uuid },
    AttachMobileTunFd { fd: i32, mtu: u32 },
}

pub struct PilotCoreFacade {
    core: PilotCore,
    mobile_tun_fd: Option<(i32, u32)>,
}

impl PilotCoreFacade {
    pub fn open(data_dir: Option<PathBuf>) -> Result<Self> {
        Ok(Self {
            core: PilotCore::open(data_dir)?,
            mobile_tun_fd: None,
        })
    }

    pub fn inner(&self) -> &PilotCore {
        &self.core
    }

    pub async fn execute_json(&mut self, command_json: &str) -> String {
        let cmd: FacadeCommand = match serde_json::from_str(command_json) {
            Ok(c) => c,
            Err(e) => return json!({ "ok": false, "error": e.to_string() }).to_string(),
        };
        let res: Result<Value> = match cmd {
            FacadeCommand::Overview => {
                Ok(serde_json::to_value(self.core.overview().await).unwrap())
            }
            FacadeCommand::ListProxies => self
                .core
                .list_proxies()
                .await
                .and_then(|v| Ok(serde_json::to_value(v)?)),
            FacadeCommand::SelectProxy { group, target } => self
                .core
                .select_proxy(group, target)
                .await
                .map(|_| json!({ "selected": true })),
            FacadeCommand::SetRoutingMode { mode } => self
                .core
                .set_routing_mode(&mode)
                .await
                .and_then(|v| Ok(serde_json::to_value(v)?)),
            FacadeCommand::StartEngine => self
                .core
                .start_engine()
                .await
                .and_then(|v| Ok(serde_json::to_value(v)?)),
            FacadeCommand::StopEngine => self
                .core
                .stop_engine()
                .await
                .and_then(|v| Ok(serde_json::to_value(v)?)),
            FacadeCommand::SyncProfile { profile_id } => self
                .core
                .sync_profile(profile_id)
                .await
                .and_then(|v| Ok(serde_json::to_value(v)?)),
            FacadeCommand::AttachMobileTunFd { fd, mtu } => {
                self.mobile_tun_fd = Some((fd, mtu));
                Ok(json!({
                    "attached": true,
                    "fd": fd,
                    "mtu": mtu,
                    "target_phase": "009-C"
                }))
            }
        };
        match res {
            Ok(data) => json!({ "ok": true, "data": data }).to_string(),
            Err(e) => json!({ "ok": false, "error": e.to_string() }).to_string(),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn facade_roundtrips_json_commands_and_tun_fd_hook() {
        let dir = std::env::temp_dir().join(format!("pilot-ffi-{}", Uuid::new_v4()));
        let mut facade = PilotCoreFacade::open(Some(dir.clone())).unwrap();
        let ov: Value =
            serde_json::from_str(&facade.execute_json(r#"{"command":"overview"}"#).await).unwrap();
        assert_eq!(ov["ok"], true);
        assert_eq!(ov["data"]["license"], "GPL-3.0-only");

        let tun: Value = serde_json::from_str(
            &facade
                .execute_json(r#"{"command":"attach_mobile_tun_fd","fd":42,"mtu":1500}"#)
                .await,
        )
        .unwrap();
        assert_eq!(tun["ok"], true);
        assert_eq!(tun["data"]["fd"], 42);
        let _ = std::fs::remove_dir_all(&dir);
    }
}
