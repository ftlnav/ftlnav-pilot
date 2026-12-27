# FTL Nav Pilot

FTL Nav Pilot 是 FTL Navigation 体系的原生跨平台代理客户端（按 ADR-0012 采用 GPL-3.0-only 开源协议与统一 Flutter + 进程内 Rust FFI 架构）。

## 架构总览（ADR-0012 · 统一 Flutter + 进程内 Rust FFI）

- **`crates/pilot-core`**：纯 Rust、与 UI 完全解耦的跨平台核心库：
  - 严格实现冻结协议 `native-pairing-v1`（Ed25519 公钥先固定后披露、6 位可视化核对码、持久化防重放、24 小时非滑动复审与 SHA-256 修订验签）
  - 支持多 Hub 原生配对、标准 Clash/FlClash HTTPS 订阅、本地 YAML 与 `hysteria2://` / `vless://` 单节点链接导入
  - 逻辑路由槽位（`proxy` / `final` / `gfw` / `cn` / `fallback`）在 Hub 代理组命名风格热推送切换时无损保留
  - `ProxyEngine` 抽象与仅回环受保护的 `MihomoEngine` 管理（含 Win32 Job Object 侧车守护、Wintun TUN 提权助手与 Android `tun_fd` 挂载）
  - 完整客户端视角三态实时遥测（`PROXY` / `DIRECT` / `REJECT`）、按需实时 DNS 日志流、离线 MMDB GeoIP 与 13+ 项多端同步服务状态探测
  - Windows DPAPI / Unix `0600` 凭据加密存储与安全可恢复的 Windows 系统代理开关
- **`crates/pilot-ffi`**：进程内 C-ABI 动态库（Windows `pilot_core_ffi.dll` / Android `libpilot_core_ffi.so`），通过 Dart `dart:ffi` + 独立后台 Isolate 零阻塞直调，彻底消除副进程与本地 HTTP 序列化开销。
- **`apps/pilot_app`**：统一 Flutter GPU 跨端应用：
  - **Windows 桌面端（`009-G`）**：Win32 原生无边框壳（支持拖拽、四边缩放、Aero Snap 与系统深浅色）、原生系统托盘、Win32 命名单实例互斥唤醒、四套结构皮肤（默认航行控制台、`Flight HUD`、`Classic`、`Minimal`）、2D/3D 实时昼夜光照地图与右侧滑出 13+ 服务状态抽屉。
  - **Android 移动端（`009-C`）**：响应式移动适配壳（底部导航 + 全套复用页面与皮肤）+ 薄 Kotlin `PilotVpnService`（系统 VPN 授权、自应用防回环、前台通知与 `tun_fd` 交接）+ W^X 合规 `libmihomo.so` 引擎。

> 原 Tauri v2 桌面端（`0.1.0-alpha.4`）已完整保留于只读归档标签 `archive/tauri-0.1.0-alpha.4`。
