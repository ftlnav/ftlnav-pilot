# FTL Nav Pilot

FTL Nav Pilot is the native cross-platform client for the FTL Navigation ecosystem (licensed under GPL-3.0-only; unified Flutter + in-process Rust FFI architecture per ADR-0012).

## Architecture (ADR-0012 · Unified Flutter + Rust FFI)

- **`crates/pilot-core`**: Pure-Rust, UI-agnostic client engine implementing:
  - Frozen `native-pairing-v1` Hub pairing (strict Ed25519 pin-before-disclosure, 6-digit visual confirmation, persisted nonce replay protection, 24h Owner re-approval ceiling, SHA-256 verified config revisions)
  - Multi-Hub profiles + Clash/FlClash HTTPS & local YAML + `hysteria2://` / `vless://` direct URI import
  - Atomic Mihomo config synthesis preserving logical routing slot selections (`proxy`, `final`, `gfw`, `cn`, `fallback`) across Hub hot-push naming presets
  - `ProxyEngine` trait + loopback-bound `MihomoEngine` manager with Win32 Job Object (`KILL_ON_JOB_CLOSE`) guard and Wintun TUN / Android `tun_fd` support
  - Full client-local telemetry (`PROXY`, `DIRECT`, `REJECT`) with offline MMDB GeoIP, live DNS stream, and 13+ Hub-synced service probes
  - OS-protected storage (Windows DPAPI / Unix `0600`) and guarded Windows system proxy helper
- **`crates/pilot-ffi`**: In-process C-ABI shared library (`pilot_core_ffi.dll` on Windows, `libpilot_core_ffi.so` on Android `arm64-v8a`) exposing `PilotCore` directly to Dart `dart:ffi` off the UI thread via a dedicated worker Isolate (single-process idle footprint, zero secondary HTTP daemon).
- **`apps/pilot_app`**: Unified Flutter GPU application serving both:
  - **Windows Desktop (`009-G`)**: Native Win32 frameless chrome (`WM_NCCALCSIZE` / `WM_NCHITTEST` Aero Snap), native `Shell_NotifyIconW` system tray, Win32 named single-instance mutex + wake, 4 FTL skins (`Command Deck` default, `Flight HUD`, `Classic`, `Minimal`), `Dark/Light/OLED/System` themes, 2D/3D live solar GeoIP globe, and 13+ synced service probe drawer.
  - **Android Mobile (`009-C`)**: Responsive adaptive mobile shell (`< 720dp`) sharing the exact same Flutter views & `pilot-core` FFI library, paired with a thin Kotlin `PilotVpnService` (`VpnService`, self-app loop exclusion, foreground notification, `tun_fd` handoff) and W^X-compliant `libmihomo.so` execution.

> Legacy Tauri v2 desktop shell (`0.1.0-alpha.4`) is preserved immutably under Git tag `archive/tauri-0.1.0-alpha.4`.
