# FTL Nav Pilot

FTL Nav Pilot 是 FTL Navigation 体系的原生跨平台代理客户端（按 ADR-0011 路线 4 采用 GPL-3.0-only 开源协议）。

## 架构总览（ADR-0011 路线 4）

- **`crates/pilot-core`**：纯 Rust、与 UI 完全解耦的跨平台核心库：
  - 严格实现冻结协议 `native-pairing-v1`（Ed25519 公钥先固定后披露、6 位可视化核对码、持久化防重放、24 小时非滑动复审与 SHA-256 修订验签）
  - 支持多 Hub 原生配对、标准 Clash/FlClash HTTPS 订阅、本地 YAML 与 `hysteria2://` / `vless://` 单节点链接导入
  - 逻辑路由槽位（`proxy` / `final` / `gfw` / `cn` / `fallback`）在 Hub 代理组命名风格热推送切换时无损保留
  - `ProxyEngine` 抽象与仅回环受保护的 `MihomoEngine` sidecar 进程管理
  - 完整客户端视角三态实时遥测（`PROXY` / `DIRECT` / `REJECT`）与离线 GeoIP / 时区标注
  - Windows DPAPI / Unix `0600` 凭据加密存储与安全可恢复的 Windows 系统代理开关
  - 为 `009-C` Android `VpnService` / `tunFd` 预留的 `PilotCoreFacade` FFI 门面
- **`apps/desktop/web`**：基于 `@dashboard-collections/framework`（MIT）构建的桌面前端，原生支持四套结构皮肤（默认航行控制台）、2D/3D 昼夜光照地图与中英双语。
- **`apps/desktop/src-tauri`**：Tauri v2 Windows 原生桌面壳（`ftlnav-pilot.exe`）。
