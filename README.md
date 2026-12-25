# FTL Nav Pilot

FTL Nav Pilot is the native multi-platform client for the FTL Navigation ecosystem (licensed under GPL-3.0-only per ADR-0011 Route 4).

## Architecture (ADR-0011 Route 4)

- **`crates/pilot-core`**: Pure-Rust, UI-agnostic client engine implementing:
  - Frozen `native-pairing-v1` Hub pairing (strict Ed25519 pin-before-disclosure, 6-digit visual confirmation, persisted nonce replay protection, 24h Owner re-approval ceiling, SHA-256 verified config revisions)
  - Multi-Hub profiles + Clash/FlClash HTTPS & local YAML + `hysteria2://` / `vless://` direct URI import
  - Atomic Mihomo config synthesis that preserves logical routing slot selections (`proxy`, `final`, `gfw`, `cn`, `fallback`) across Hub hot-push naming presets
  - `ProxyEngine` trait + loopback-bound `MihomoEngine` sidecar manager
  - Full client-local telemetry (`PROXY`, `DIRECT`, `REJECT`) with offline GeoIP and IANA timezone enrichment
  - OS-protected storage (Windows DPAPI / Unix `0600`) and guarded Windows system proxy helper
  - `PilotCoreFacade` (`ffi.rs`) prepared for `009-C` Android `VpnService` + `tunFd` and macOS/Linux
- **`apps/desktop/web`**: React 19 + TypeScript + Vite desktop UI consuming `@dashboard-collections/framework` (`0.5.0-rc.10`) with all 4 skins (Command Deck default, Flight HUD, Classic, Minimal), 2D/3D Solar `<GeoFlowMap />`, and ZH-CN / EN bilingual support.
- **`apps/desktop/src-tauri`**: Tauri v2 native Windows desktop shell (`ftlnav-pilot.exe`).
