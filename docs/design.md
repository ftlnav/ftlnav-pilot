# FTL Nav Pilot Design (ADR-0011 Route 4)

## 1. Crate & License Boundaries
- `@dashboard-collections/framework` (MIT): Reusable UI shell, skins, 2D/3D Solar `GeoFlowMap`, `TimeSeriesChart`, `GraphView`, `DataTable`, `SecretReveal`, `QRDisplay`.
- `ftlnav-spec` (Apache-2.0): Frozen `native-pairing-v1` wire frames, RFC 8785 JCS canonicalization, and Ed25519 verification.
- `ftlnav-pilot` (GPL-3.0-only): Client runtime + Mihomo sidecar integration.

## 2. Core Data Flow
1. User pairs with one or more FTL Nav Hubs via `<origin>/pair#...` or `.ftlnav-pair` bundle (with pinned Hub Ed25519 verify key), or imports a Clash HTTPS URL / local YAML / `hysteria2://` / `vless://` URI.
2. `pilot-core` seals device private keys and bearer secrets via Windows DPAPI (`CryptProtectData`) on Windows or `0600` private files on Unix.
3. On connect or Hub hot-push refresh, `pilot-core` synthesizes a verified Mihomo configuration preserving logical slot selections across naming preset transitions, reloads `MihomoEngine` over its authenticated loopback controller, and collects full `PROXY`/`DIRECT`/`REJECT` telemetry.
4. `PilotCoreFacade` exposes a JSON-command + state-snapshot boundary ready for `009-C` UniFFI/JNI mobile bindings.
