//! Multi-Hub profile registry, Clash/URI importer, and Mihomo config synthesizer.
//!
//! Guarantees logical routing slot preservation (`proxy`, `final`, `gfw`, `cn`, `fallback`)
//! when Hub hot-pushes a new `group_naming_preset` (`minimal_en`, `professional`,
//! `bilingual_emoji`, `star_wars`) or policy update.

use crate::pairing::PairedHubRecord;
use anyhow::{Context, Result, anyhow, bail, ensure};
use serde::{Deserialize, Serialize};
use serde_yaml::{Mapping, Value as YamlValue};
use std::collections::BTreeMap;
use url::Url;
use uuid::Uuid;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ProfileKind {
    PairedHub,
    ClashSubscriptionUrl,
    LocalYaml,
    DirectUri,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ProfileEntry {
    pub id: Uuid,
    pub name: String,
    pub kind: ProfileKind,
    pub active: bool,
    pub created_at: i64,
    pub updated_at: i64,
    #[serde(default)]
    pub source_url_sealed: Option<String>,
    #[serde(default)]
    pub paired_hub: Option<PairedHubRecord>,
    #[serde(default)]
    pub routing_mode: Option<String>,
    #[serde(default)]
    pub group_naming_preset: Option<String>,
    #[serde(default)]
    pub proxy_count: usize,
    #[serde(default)]
    pub group_count: usize,
    #[serde(default)]
    pub rule_count: usize,
    #[serde(default)]
    pub revision: u64,
    /// User's chosen proxy per logical slot (`proxy`, `final`, `gfw`, `cn`, `fallback`).
    /// Survives Hub hot-push naming preset changes!
    #[serde(default)]
    pub logical_slot_selections: BTreeMap<String, String>,
    /// Raw verified YAML stored relative to `PrivateStore` (e.g. `profiles/<id>.yaml`).
    pub yaml_file: String,
}

/// Known group names across all 4 Hub naming presets mapped to their canonical logical slot.
pub fn infer_logical_slot(group_name: &str) -> Option<&'static str> {
    let trimmed = group_name.trim();
    match trimmed {
        "PROXY" | "Outbound-Proxy" | "🚀 节点选择 (PROXY)" | "🚀 超空间跃迁 (Hyperdrive)" => {
            Some("proxy")
        }
        "FINAL" | "Default-Route" | "🐟 兜底分流 (FINAL)" | "🌌 航线总控 (Navicomputer)" => {
            Some("final")
        }
        "GFW" | "Restricted-Net" | "🧱 受限名单 (GFW)" | "🛡️ 帝国封锁区 (Blockade)" => {
            Some("gfw")
        }
        "CN" | "CN-Direct" | "🇨🇳 国内直连 (CN)" | "🪐 核心星区 (Core Worlds)" => {
            Some("cn")
        }
        "FTL-FALLBACK" | "Auto-Failover" | "⚡ 自动容灾" | "⚡ 千年隼优选 (Falcon)" => {
            Some("fallback")
        }
        _ => {
            let lower = trimmed.to_ascii_lowercase();
            if lower.contains("hyperdrive") || lower.contains("proxy") {
                Some("proxy")
            } else if lower.contains("navicomputer")
                || lower.contains("final")
                || lower.contains("default-route")
            {
                Some("final")
            } else if lower.contains("blockade")
                || lower.contains("gfw")
                || lower.contains("restricted")
            {
                Some("gfw")
            } else if lower.contains("core worlds") || lower == "cn" || lower.contains("cn-direct")
            {
                Some("cn")
            } else if lower.contains("falcon")
                || lower.contains("fallback")
                || lower.contains("failover")
            {
                Some("fallback")
            } else {
                None
            }
        }
    }
}

/// Maps a previously selected target (which might itself be a group name from an older preset!)
/// to the equivalent target in the new YAML's group/proxy universe.
pub fn resolve_preserved_target(
    old_target: &str,
    available_targets: &[String],
    slot_to_new_group_name: &BTreeMap<&'static str, String>,
) -> Option<String> {
    if available_targets.iter().any(|t| t == old_target) {
        return Some(old_target.to_string());
    }
    if let Some(target_slot) = infer_logical_slot(old_target)
        && let Some(new_group_name) = slot_to_new_group_name.get(target_slot)
        && available_targets.iter().any(|t| t == new_group_name)
    {
        return Some(new_group_name.clone());
    }
    None
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct ParsedYamlSummary {
    pub proxy_names: Vec<String>,
    pub group_names: Vec<String>,
    pub rule_count: usize,
    pub slot_to_group: BTreeMap<String, String>,
}

pub fn inspect_mihomo_yaml(yaml_text: &str) -> Result<ParsedYamlSummary> {
    let doc: YamlValue = serde_yaml::from_str(yaml_text).context("parse Clash/Mihomo YAML")?;
    let map = doc
        .as_mapping()
        .ok_or_else(|| anyhow!("Mihomo YAML root must be a mapping"))?;

    let mut proxy_names = Vec::new();
    if let Some(proxies) = map
        .get(YamlValue::String("proxies".into()))
        .and_then(YamlValue::as_sequence)
    {
        for p in proxies {
            if let Some(name) = p.get("name").and_then(YamlValue::as_str) {
                proxy_names.push(name.to_string());
            }
        }
    }

    let mut group_names = Vec::new();
    let mut slot_to_group = BTreeMap::new();
    if let Some(groups) = map
        .get(YamlValue::String("proxy-groups".into()))
        .and_then(YamlValue::as_sequence)
    {
        for g in groups {
            if let Some(name) = g.get("name").and_then(YamlValue::as_str) {
                group_names.push(name.to_string());
                if let Some(slot) = infer_logical_slot(name) {
                    slot_to_group.insert(slot.to_string(), name.to_string());
                }
            }
        }
    }

    let rules_len = map
        .get(YamlValue::String("rules".into()))
        .and_then(YamlValue::as_sequence)
        .map_or(0, Vec::len);
    let providers_len = map
        .get(YamlValue::String("rule-providers".into()))
        .and_then(YamlValue::as_mapping)
        .map_or(0, Mapping::len);
    let rule_count = rules_len + providers_len;

    ensure!(
        !proxy_names.is_empty() || !group_names.is_empty(),
        "YAML must define at least one proxy or proxy-group"
    );

    Ok(ParsedYamlSummary {
        proxy_names,
        group_names,
        rule_count,
        slot_to_group,
    })
}

/// Synthesizes a safe Mihomo runtime configuration YAML from a profile YAML:
/// - Injects `mixed-port`, `allow-lan`, `bind-address` (`*` when `allow_lan`, else `127.0.0.1`)
/// - Prepends user `custom_rule_overrides` at highest priority in `rules:` (`009-I`)
/// - Always keeps `external-controller: 127.0.0.1:<ctrl_port>` strictly loopback + CSPRNG `secret`
/// - Computes which `(group_name, chosen_target)` selections should be re-applied immediately
///   after reload so user choices survive Hub hot-push preset renames!
#[allow(clippy::too_many_arguments)]
pub fn synthesize_runtime_yaml(
    profile_yaml: &str,
    mixed_port: u16,
    allow_lan: bool,
    tun_enabled: bool,
    dns_capture: bool,
    controller_port: u16,
    controller_secret: &str,
    routing_mode: &str,
    saved_slot_selections: &BTreeMap<String, String>,
    custom_rule_overrides: &[String],
) -> Result<(String, Vec<(String, String)>)> {
    let mut doc: YamlValue = serde_yaml::from_str(profile_yaml).context("parse profile YAML")?;
    let map = doc
        .as_mapping_mut()
        .ok_or_else(|| anyhow!("profile YAML root must be a mapping"))?;

    map.insert(
        YamlValue::String("mixed-port".into()),
        YamlValue::Number(mixed_port.into()),
    );
    map.insert(
        YamlValue::String("allow-lan".into()),
        YamlValue::Bool(allow_lan),
    );
    map.insert(
        YamlValue::String("bind-address".into()),
        YamlValue::String(if allow_lan { "*" } else { "127.0.0.1" }.into()),
    );
    let mihomo_mode = match routing_mode {
        "global" => "global",
        "direct" => "direct",
        _ => "rule",
    };
    map.insert(
        YamlValue::String("mode".into()),
        YamlValue::String(mihomo_mode.into()),
    );
    map.insert(
        YamlValue::String("log-level".into()),
        YamlValue::String(if dns_capture { "debug" } else { "info" }.into()),
    );
    map.insert(
        YamlValue::String("external-controller".into()),
        YamlValue::String(format!("127.0.0.1:{controller_port}")),
    );
    map.insert(
        YamlValue::String("secret".into()),
        YamlValue::String(controller_secret.to_string()),
    );

    // Explicit TUN block (only enabled when caller verified elevation + wintun availability).
    let mut tun_map = Mapping::new();
    tun_map.insert("enable".into(), YamlValue::Bool(tun_enabled));
    if tun_enabled {
        tun_map.insert("stack".into(), "system".into());
        tun_map.insert("auto-route".into(), YamlValue::Bool(true));
        tun_map.insert("auto-detect-interface".into(), YamlValue::Bool(true));
        tun_map.insert(
            "dns-hijack".into(),
            YamlValue::Sequence(vec!["any:53".into()]),
        );
        // Ensure a valid DNS resolver is configured when TUN hijacks port 53.
        if !map.contains_key(YamlValue::String("dns".into())) {
            let mut dns_map = Mapping::new();
            dns_map.insert("enable".into(), YamlValue::Bool(true));
            dns_map.insert("enhanced-mode".into(), "fake-ip".into());
            dns_map.insert("listen".into(), "127.0.0.1:1053".into());
            dns_map.insert(
                "nameserver".into(),
                YamlValue::Sequence(vec!["223.5.5.5".into(), "119.29.29.29".into()]),
            );
            dns_map.insert(
                "fallback".into(),
                YamlValue::Sequence(vec!["1.1.1.1".into(), "8.8.8.8".into()]),
            );
            map.insert(YamlValue::String("dns".into()), YamlValue::Mapping(dns_map));
        }
    }
    map.insert(YamlValue::String("tun".into()), YamlValue::Mapping(tun_map));

    // Prepend user custom rule overrides at highest priority in `rules:` (`009-I`)
    if !custom_rule_overrides.is_empty() {
        let mut next_rules: Vec<YamlValue> = custom_rule_overrides
            .iter()
            .map(|r| r.trim())
            .filter(|r| !r.is_empty() && !r.contains('\n') && !r.contains('\r'))
            .map(|r| YamlValue::String(r.to_string()))
            .collect();
        if let Some(existing) = map
            .get(YamlValue::String("rules".into()))
            .and_then(YamlValue::as_sequence)
        {
            next_rules.extend(existing.iter().cloned());
        }
        map.insert(
            YamlValue::String("rules".into()),
            YamlValue::Sequence(next_rules),
        );
    }

    // Map new group names by logical slot to preserve user selections across preset changes.
    let mut slot_to_new_group: BTreeMap<&'static str, String> = BTreeMap::new();
    let mut group_options: Vec<(String, &'static str, Vec<String>)> = Vec::new();
    if let Some(groups) = map
        .get(YamlValue::String("proxy-groups".into()))
        .and_then(YamlValue::as_sequence)
    {
        for g in groups {
            let Some(name) = g.get("name").and_then(YamlValue::as_str) else {
                continue;
            };
            let Some(slot) = infer_logical_slot(name) else {
                continue;
            };
            slot_to_new_group.insert(slot, name.to_string());
            let opts: Vec<String> = g
                .get("proxies")
                .and_then(YamlValue::as_sequence)
                .map(|seq| {
                    seq.iter()
                        .filter_map(YamlValue::as_str)
                        .map(ToOwned::to_owned)
                        .collect()
                })
                .unwrap_or_default();
            group_options.push((name.to_string(), slot, opts));
        }
    }

    let mut preserved_selections = Vec::new();
    for (group_name, slot, opts) in group_options {
        if let Some(saved_target) = saved_slot_selections.get(slot)
            && let Some(resolved) =
                resolve_preserved_target(saved_target, &opts, &slot_to_new_group)
        {
            preserved_selections.push((group_name, resolved));
        }
    }

    let rendered = serde_yaml::to_string(&doc)?;
    Ok((rendered, preserved_selections))
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct LocalRuleMatch {
    pub target: String,
    pub matched_rule: String,
    pub target_group: String,
    pub source: String, // "custom_override" | "profile_rule" | "fallback"
    pub evaluated_rules: usize,
}

/// Evaluates custom overrides + active profile rules locally for any domain/IP (`009-I`).
pub fn explain_local_rule(
    profile_yaml: Option<&str>,
    custom_overrides: &[String],
    target: &str,
) -> LocalRuleMatch {
    let needle = target.trim().to_ascii_lowercase();
    let mut evaluated = 0usize;

    let matches_rule = |rule_line: &str| -> Option<String> {
        let parts: Vec<&str> = rule_line.split(',').map(str::trim).collect();
        if parts.len() < 2 {
            return None;
        }
        let kind = parts[0].to_ascii_uppercase();
        if kind == "MATCH" {
            return Some(parts[1].to_string());
        }
        if parts.len() < 3 {
            return None;
        }
        let pat = parts[1].to_ascii_lowercase();
        let action = parts[2].to_string();
        let hit = match kind.as_str() {
            "DOMAIN" => needle == pat,
            "DOMAIN-SUFFIX" => needle == pat || needle.ends_with(&format!(".{pat}")),
            "DOMAIN-KEYWORD" => !pat.is_empty() && needle.contains(&pat),
            "IP-CIDR" | "IP-CIDR6" => pat.split('/').next().is_some_and(|ip| ip == needle),
            _ => false,
        };
        if hit { Some(action) } else { None }
    };

    for r in custom_overrides {
        let trimmed = r.trim();
        if trimmed.is_empty() {
            continue;
        }
        evaluated += 1;
        if let Some(group) = matches_rule(trimmed) {
            return LocalRuleMatch {
                target: target.trim().to_string(),
                matched_rule: trimmed.to_string(),
                target_group: group,
                source: "custom_override".into(),
                evaluated_rules: evaluated,
            };
        }
    }

    if let Some(yaml) = profile_yaml
        && let Ok(doc) = serde_yaml::from_str::<YamlValue>(yaml)
        && let Some(rules) = doc.get("rules").and_then(YamlValue::as_sequence)
    {
        for item in rules {
            let Some(line) = item.as_str() else {
                continue;
            };
            evaluated += 1;
            if let Some(group) = matches_rule(line) {
                return LocalRuleMatch {
                    target: target.trim().to_string(),
                    matched_rule: line.to_string(),
                    target_group: group,
                    source: "profile_rule".into(),
                    evaluated_rules: evaluated,
                };
            }
        }
    }

    LocalRuleMatch {
        target: target.trim().to_string(),
        matched_rule: "MATCH,FINAL".into(),
        target_group: "FINAL".into(),
        source: "fallback".into(),
        evaluated_rules: evaluated,
    }
}

/// Parses one or more direct proxy URIs (`hysteria2://`, `hy2://`, `vless://`) into a complete
/// Mihomo YAML profile so users can also import individual nodes alongside Hub Native Pairing.
pub fn parse_direct_uris_to_yaml(raw_input: &str, profile_name: &str) -> Result<String> {
    let mut proxies: Vec<YamlValue> = Vec::new();
    let mut proxy_names: Vec<String> = Vec::new();

    for (idx, line) in raw_input
        .lines()
        .map(str::trim)
        .filter(|l| !l.is_empty() && !l.starts_with('#'))
        .enumerate()
    {
        let parsed =
            Url::parse(line).with_context(|| format!("invalid proxy URI on line {}", idx + 1))?;
        match parsed.scheme() {
            "hysteria2" | "hy2" => {
                let host = parsed
                    .host_str()
                    .ok_or_else(|| anyhow!("hysteria2 URI missing host"))?;
                let port = parsed.port().unwrap_or(443);
                let password = percent_decode(parsed.username());
                ensure!(!password.is_empty(), "hysteria2 URI missing password");
                let mut q: BTreeMap<String, String> = parsed
                    .query_pairs()
                    .map(|(k, v)| (k.into_owned(), v.into_owned()))
                    .collect();
                let name = parsed
                    .fragment()
                    .map(percent_decode)
                    .filter(|s| !s.is_empty())
                    .unwrap_or_else(|| format!("Hysteria2-{host}-{}", idx + 1));

                let mut m = Mapping::new();
                m.insert("name".into(), name.clone().into());
                m.insert("type".into(), "hysteria2".into());
                m.insert("server".into(), host.into());
                m.insert("port".into(), port.into());
                m.insert("password".into(), password.into());
                if let Some(sni) = q.remove("sni") {
                    m.insert("sni".into(), sni.into());
                }
                if let Some(insecure) = q.remove("insecure") {
                    m.insert(
                        "skip-cert-verify".into(),
                        YamlValue::Bool(insecure == "1" || insecure.eq_ignore_ascii_case("true")),
                    );
                }
                proxies.push(YamlValue::Mapping(m));
                proxy_names.push(name);
            }
            "vless" => {
                let host = parsed
                    .host_str()
                    .ok_or_else(|| anyhow!("vless URI missing host"))?;
                let port = parsed.port().unwrap_or(443);
                let uuid = parsed.username();
                ensure!(!uuid.is_empty(), "vless URI missing UUID");
                let q: BTreeMap<String, String> = parsed
                    .query_pairs()
                    .map(|(k, v)| (k.into_owned(), v.into_owned()))
                    .collect();
                let name = parsed
                    .fragment()
                    .map(percent_decode)
                    .filter(|s| !s.is_empty())
                    .unwrap_or_else(|| format!("VLESS-{host}-{}", idx + 1));

                let mut m = Mapping::new();
                m.insert("name".into(), name.clone().into());
                m.insert("type".into(), "vless".into());
                m.insert("server".into(), host.into());
                m.insert("port".into(), port.into());
                m.insert("uuid".into(), uuid.into());
                m.insert("udp".into(), YamlValue::Bool(true));
                if let Some(flow) = q.get("flow")
                    && !flow.is_empty()
                {
                    m.insert("flow".into(), flow.clone().into());
                }
                if q.get("security")
                    .is_some_and(|s| s == "reality" || s == "tls")
                {
                    m.insert("tls".into(), YamlValue::Bool(true));
                }
                if let Some(sni) = q.get("sni") {
                    m.insert("servername".into(), sni.clone().into());
                }
                if let Some(fp) = q.get("fp") {
                    m.insert("client-fingerprint".into(), fp.clone().into());
                }
                if q.get("security").is_some_and(|s| s == "reality") {
                    let mut ro = Mapping::new();
                    if let Some(pbk) = q.get("pbk") {
                        ro.insert("public-key".into(), pbk.clone().into());
                    }
                    if let Some(sid) = q.get("sid") {
                        ro.insert("short-id".into(), sid.clone().into());
                    }
                    m.insert("reality-opts".into(), YamlValue::Mapping(ro));
                }
                proxies.push(YamlValue::Mapping(m));
                proxy_names.push(name);
            }
            other => {
                bail!("unsupported proxy URI scheme '{other}' (supported: hysteria2://, vless://)")
            }
        }
    }

    ensure!(
        !proxies.is_empty(),
        "no valid hysteria2:// or vless:// URIs found"
    );

    let mut root = Mapping::new();
    root.insert("proxies".into(), YamlValue::Sequence(proxies));

    let mut proxy_group_list: Vec<YamlValue> =
        proxy_names.iter().cloned().map(Into::into).collect();
    proxy_group_list.push("DIRECT".into());

    let mut g_proxy = Mapping::new();
    g_proxy.insert("name".into(), "PROXY".into());
    g_proxy.insert("type".into(), "select".into());
    g_proxy.insert("proxies".into(), YamlValue::Sequence(proxy_group_list));

    let mut g_final = Mapping::new();
    g_final.insert("name".into(), "FINAL".into());
    g_final.insert("type".into(), "select".into());
    g_final.insert(
        "proxies".into(),
        YamlValue::Sequence(vec!["PROXY".into(), "DIRECT".into()]),
    );

    root.insert(
        "proxy-groups".into(),
        YamlValue::Sequence(vec![
            YamlValue::Mapping(g_proxy),
            YamlValue::Mapping(g_final),
        ]),
    );
    root.insert(
        "rules".into(),
        YamlValue::Sequence(vec![
            "IP-CIDR,127.0.0.0/8,DIRECT,no-resolve".into(),
            "IP-CIDR,10.0.0.0/8,DIRECT,no-resolve".into(),
            "IP-CIDR,192.168.0.0/16,DIRECT,no-resolve".into(),
            "MATCH,FINAL".into(),
        ]),
    );
    let _ = profile_name;
    Ok(serde_yaml::to_string(&YamlValue::Mapping(root))?)
}

fn percent_decode(raw: &str) -> String {
    let mut out = Vec::with_capacity(raw.len());
    let bytes = raw.as_bytes();
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%'
            && i + 2 < bytes.len()
            && let Ok(val) = u8::from_str_radix(&raw[i + 1..i + 3], 16)
        {
            out.push(val);
            i += 3;
            continue;
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn preserves_logical_slot_selections_across_hub_hot_push_preset_rename() {
        // User selected "Bay 94 VLESS+REALITY" in slot `proxy` and `PROXY` group inside slot `final`
        // under `minimal_en` preset; Hub hot-pushes `star_wars` preset!
        let mut saved = BTreeMap::new();
        saved.insert("proxy".to_string(), "Bay 94 VLESS+REALITY".to_string());
        saved.insert("final".to_string(), "PROXY".to_string());
        saved.insert("cn".to_string(), "DIRECT".to_string());

        let star_wars_yaml = r#"
proxies:
  - name: "Bay 94 Hysteria2"
    type: hysteria2
    server: lax.example.invalid
    port: 443
    password: secret
  - name: "Bay 94 VLESS+REALITY"
    type: vless
    server: lax.example.invalid
    port: 443
    uuid: 00000000-0000-4000-8000-000000000001
proxy-groups:
  - name: "🚀 超空间跃迁 (Hyperdrive)"
    type: select
    proxies: ["Bay 94 Hysteria2", "Bay 94 VLESS+REALITY"]
  - name: "🌌 航线总控 (Navicomputer)"
    type: select
    proxies: ["DIRECT", "🚀 超空间跃迁 (Hyperdrive)"]
  - name: "🪐 核心星区 (Core Worlds)"
    type: select
    proxies: ["DIRECT", "🚀 超空间跃迁 (Hyperdrive)"]
rules:
  - "MATCH,🌌 航线总控 (Navicomputer)"
"#;

        let (rendered, preserved) = synthesize_runtime_yaml(
            star_wars_yaml,
            17890,
            false,
            false,
            false,
            19090,
            "secret123",
            "rule",
            &saved,
            &["DOMAIN-SUFFIX,openai.com,DIRECT".to_string()],
        )
        .unwrap();
        assert!(rendered.contains("enable: false"));
        assert!(rendered.contains("DOMAIN-SUFFIX,openai.com,DIRECT"));
        let explained = explain_local_rule(
            Some(star_wars_yaml),
            &["DOMAIN-SUFFIX,openai.com,DIRECT".to_string()],
            "api.openai.com",
        );
        assert_eq!(explained.source, "custom_override");
        assert_eq!(explained.target_group, "DIRECT");

        let (tun_rendered, _) = synthesize_runtime_yaml(
            star_wars_yaml,
            17890,
            false,
            true,
            true,
            19090,
            "secret123",
            "rule",
            &saved,
            &[],
        )
        .unwrap();
        assert!(tun_rendered.contains("auto-route: true"));
        assert!(tun_rendered.contains("log-level: debug"));

        assert!(rendered.contains("mixed-port: 17890"));
        assert!(rendered.contains("external-controller: 127.0.0.1:19090"));
        assert!(rendered.contains("allow-lan: false"));

        // Exact user selections preserved AND `PROXY` transparently remapped to Star Wars Hyperdrive group!
        assert!(preserved.contains(&(
            "🚀 超空间跃迁 (Hyperdrive)".to_string(),
            "Bay 94 VLESS+REALITY".to_string()
        )));
        assert!(preserved.contains(&(
            "🌌 航线总控 (Navicomputer)".to_string(),
            "🚀 超空间跃迁 (Hyperdrive)".to_string()
        )));
        assert!(preserved.contains(&(
            "🪐 核心星区 (Core Worlds)".to_string(),
            "DIRECT".to_string()
        )));
    }

    #[test]
    fn parses_hysteria2_and_vless_reality_uris() {
        let uris = "\
hysteria2://pass123@lax.example.invalid:8443?sni=lax.example.invalid#Bay94-Hy2\n\
vless://00000000-0000-4000-8000-000000000001@lax.example.invalid:443?security=reality&sni=www.example.com&pbk=PUBKEY&sid=abcd1234&fp=chrome#Bay94-VLESS\n";
        let yaml = parse_direct_uris_to_yaml(uris, "Direct").unwrap();
        let summary = inspect_mihomo_yaml(&yaml).unwrap();
        assert_eq!(summary.proxy_names, vec!["Bay94-Hy2", "Bay94-VLESS"]);
        assert_eq!(summary.group_names, vec!["PROXY", "FINAL"]);
    }
}
