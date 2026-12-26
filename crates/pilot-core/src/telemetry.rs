//! Full client-local telemetry collector (`PROXY` / `DIRECT` / `REJECT`).
//!
//! Unlike Outpost (which only observes proxied traffic), Pilot runs on the user's device and
//! has authoritative visibility into all three dispositions (`PROXY`, `DIRECT`, `REJECT`).

use crate::engine::{MihomoConnection, MihomoConnectionsResponse};
use crate::geoip::{self, GeoPoint};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, VecDeque};

pub const MAX_SERIES_POINTS: usize = 360;
pub const MAX_RECENT_CONNECTIONS: usize = 500;
pub const MAX_DNS_QUERIES: usize = 500;
pub const MAX_LOG_LINES: usize = 400;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "UPPERCASE")]
pub enum Disposition {
    Proxy,
    Direct,
    Reject,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ConnectionRecord {
    pub id: String,
    pub host: String,
    pub destination_ip: String,
    pub destination_port: String,
    pub network: String,
    pub process_name: String,
    pub rule: String,
    pub rule_payload: String,
    pub chains: Vec<String>,
    pub exit_node: String,
    pub disposition: Disposition,
    pub upload_bytes: u64,
    pub download_bytes: u64,
    pub started_at: String,
    pub duration_secs: u64,
    pub active: bool,
    pub geo: Option<GeoPoint>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct DnsQueryRecord {
    pub id: String,
    pub ts: i64,
    pub domain: String,
    pub qtype: String,
    pub answer: String,
    pub source: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct RateSample {
    pub ts: i64,
    pub upload_bps: u64,
    pub download_bps: u64,
    pub proxy_bps: u64,
    pub direct_bps: u64,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct DispositionTotals {
    pub proxy_connections: u64,
    pub direct_connections: u64,
    pub reject_connections: u64,
    pub proxy_bytes: u64,
    pub direct_bytes: u64,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct LogEntry {
    pub ts: i64,
    pub level: String,
    pub component: String,
    pub message: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct GeoMapArc {
    pub id: String,
    pub from_id: String,
    pub to_id: String,
    pub disposition: Disposition,
    pub bytes: u64,
    pub active_connections: usize,
    pub label: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct GeoMapSnapshot {
    pub client_origin: GeoPoint,
    pub nodes: Vec<GeoPoint>,
    pub arcs: Vec<GeoMapArc>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct TelemetrySnapshot {
    pub upload_bps: u64,
    pub download_bps: u64,
    pub peak_upload_bps: u64,
    pub peak_download_bps: u64,
    pub upload_total_bytes: u64,
    pub download_total_bytes: u64,
    pub active_connections: usize,
    pub tcp_connections: usize,
    pub udp_connections: usize,
    pub total_requests: u64,
    pub dns_queries_total: u64,
    pub totals: DispositionTotals,
    pub series: Vec<RateSample>,
    pub connections: Vec<ConnectionRecord>,
    pub recent_requests: Vec<ConnectionRecord>,
    pub dns_queries: Vec<DnsQueryRecord>,
    pub geo_map: GeoMapSnapshot,
}

pub struct TelemetryCollector {
    last_upload_total: u64,
    last_download_total: u64,
    last_sample_ts: i64,
    upload_bps: u64,
    download_bps: u64,
    peak_upload_bps: u64,
    peak_download_bps: u64,
    series: VecDeque<RateSample>,
    seen_ids: BTreeMap<String, Disposition>,
    first_seen_ts: BTreeMap<String, i64>,
    active_conns: Vec<ConnectionRecord>,
    recent_closed: VecDeque<ConnectionRecord>,
    dns_queries: VecDeque<DnsQueryRecord>,
    dns_queries_total: u64,
    totals: DispositionTotals,
    logs: VecDeque<LogEntry>,
    client_origin: GeoPoint,
}

impl Default for TelemetryCollector {
    fn default() -> Self {
        Self::new()
    }
}

impl TelemetryCollector {
    pub fn new() -> Self {
        Self {
            last_upload_total: 0,
            last_download_total: 0,
            last_sample_ts: 0,
            upload_bps: 0,
            download_bps: 0,
            peak_upload_bps: 0,
            peak_download_bps: 0,
            series: VecDeque::with_capacity(MAX_SERIES_POINTS),
            seen_ids: BTreeMap::new(),
            first_seen_ts: BTreeMap::new(),
            active_conns: Vec::new(),
            recent_closed: VecDeque::with_capacity(MAX_RECENT_CONNECTIONS),
            dns_queries: VecDeque::with_capacity(MAX_DNS_QUERIES),
            dns_queries_total: 0,
            totals: DispositionTotals::default(),
            logs: VecDeque::with_capacity(MAX_LOG_LINES),
            client_origin: geoip::default_client_origin(),
        }
    }

    pub fn push_dns_query(
        &mut self,
        ts: i64,
        domain: impl Into<String>,
        qtype: impl Into<String>,
        answer: impl Into<String>,
        source: impl Into<String>,
    ) {
        self.dns_queries_total = self.dns_queries_total.saturating_add(1);
        if self.dns_queries.len() >= MAX_DNS_QUERIES {
            self.dns_queries.pop_front();
        }
        self.dns_queries.push_back(DnsQueryRecord {
            id: format!("dns-{}", self.dns_queries_total),
            ts,
            domain: domain.into(),
            qtype: qtype.into(),
            answer: answer.into(),
            source: source.into(),
        });
    }

    /// Updates client origin dynamically (e.g. from real probed direct exit IP + MMDB).
    pub fn set_client_origin(&mut self, origin: GeoPoint) {
        self.client_origin = origin;
    }

    /// Extracts real DNS query records from Mihomo `/logs?level=debug` messages when DNS capture is enabled.
    pub fn ingest_mihomo_log_line(&mut self, ts: i64, payload: &str) {
        let trimmed = payload.trim();
        if let Some(rest) = trimmed.strip_prefix("[DNS]") {
            let rest = rest.trim();
            let mut parts = rest.split("-->");
            let domain = parts.next().unwrap_or("").trim();
            let right = parts.next().unwrap_or("").trim();
            if !domain.is_empty() {
                let qtype = if right.contains("AAAA") {
                    "AAAA"
                } else if right.contains("HTTPS") {
                    "HTTPS"
                } else {
                    "A"
                };
                self.push_dns_query(ts, domain, qtype, right, "mihomo-dns");
            }
            return;
        }
        let lower = trimmed.to_ascii_lowercase();
        if (lower.contains("[dns]") || lower.contains("dns:")) && trimmed.contains("->") {
            let mut parts = trimmed.split("->");
            let left = parts.next().unwrap_or("");
            let right = parts.next().unwrap_or("").trim();
            let domain = left.split_whitespace().last().unwrap_or("").trim();
            if !domain.is_empty() && domain.contains('.') {
                self.push_dns_query(ts, domain, "A", right, "mihomo-dns");
            }
        }
    }

    pub fn push_log(&mut self, ts: i64, level: &str, component: &str, message: impl Into<String>) {
        if self.logs.len() >= MAX_LOG_LINES {
            self.logs.pop_front();
        }
        self.logs.push_back(LogEntry {
            ts,
            level: level.to_string(),
            component: component.to_string(),
            message: message.into(),
        });
    }

    pub fn logs(&self) -> Vec<LogEntry> {
        self.logs.iter().cloned().collect()
    }

    pub fn clear_logs(&mut self) {
        self.logs.clear();
    }

    pub fn classify_connection(conn: &MihomoConnection) -> (Disposition, String) {
        let leaf = conn.chains.first().map(String::as_str).unwrap_or("DIRECT");
        if leaf.eq_ignore_ascii_case("REJECT")
            || leaf.eq_ignore_ascii_case("REJECT-DROP")
            || conn.chains.iter().any(|c| c.eq_ignore_ascii_case("REJECT"))
        {
            (Disposition::Reject, "REJECT".into())
        } else if leaf.eq_ignore_ascii_case("DIRECT") {
            (Disposition::Direct, "DIRECT".into())
        } else {
            (Disposition::Proxy, leaf.to_string())
        }
    }

    pub fn ingest_mihomo_snapshot(
        &mut self,
        now_ts: i64,
        snap: MihomoConnectionsResponse,
        geo_resolver: &geoip::GeoIpResolver,
        record_conn_dns: bool,
    ) {
        let dt = if self.last_sample_ts > 0 && now_ts > self.last_sample_ts {
            (now_ts - self.last_sample_ts) as u64
        } else {
            1
        };
        let du = snap.upload_total.saturating_sub(self.last_upload_total);
        let dd = snap.download_total.saturating_sub(self.last_download_total);
        self.upload_bps = if self.last_sample_ts > 0 { du / dt } else { 0 };
        self.download_bps = if self.last_sample_ts > 0 { dd / dt } else { 0 };
        self.peak_upload_bps = self.peak_upload_bps.max(self.upload_bps);
        self.peak_download_bps = self.peak_download_bps.max(self.download_bps);
        self.last_upload_total = snap.upload_total;
        self.last_download_total = snap.download_total;
        self.last_sample_ts = now_ts;

        let mut next_active = Vec::with_capacity(snap.connections.len());
        let mut active_id_set = std::collections::BTreeSet::new();
        let mut proxy_bytes_sum: u64 = 0;
        let mut direct_bytes_sum: u64 = 0;

        for c in snap.connections {
            active_id_set.insert(c.id.clone());
            let (disp, exit_node) = Self::classify_connection(&c);
            let is_new = !self.seen_ids.contains_key(&c.id);
            if is_new {
                self.seen_ids.insert(c.id.clone(), disp);
                match disp {
                    Disposition::Proxy => self.totals.proxy_connections += 1,
                    Disposition::Direct => self.totals.direct_connections += 1,
                    Disposition::Reject => self.totals.reject_connections += 1,
                }
            }
            let total_c = c.upload.saturating_add(c.download);
            match disp {
                Disposition::Proxy => proxy_bytes_sum = proxy_bytes_sum.saturating_add(total_c),
                Disposition::Direct => direct_bytes_sum = direct_bytes_sum.saturating_add(total_c),
                Disposition::Reject => {}
            }
            let host = if !c.metadata.host.is_empty() {
                c.metadata.host.clone()
            } else {
                c.metadata.destination_ip.clone()
            };
            if is_new && record_conn_dns && !c.metadata.host.is_empty() {
                let answer = if !c.metadata.destination_ip.is_empty() {
                    c.metadata.destination_ip.clone()
                } else {
                    exit_node.clone()
                };
                self.push_dns_query(now_ts, c.metadata.host.clone(), "A", answer, "mihomo-conn");
            }
            let proc_name = c
                .metadata
                .process_path
                .rsplit(['/', '\\'])
                .next()
                .unwrap_or("")
                .to_string();
            let geo = geo_resolver.lookup_host_or_ip(
                if disp == Disposition::Proxy {
                    &exit_node
                } else {
                    &host
                },
                Some(&c.metadata.destination_ip),
            );
            let first_seen = *self.first_seen_ts.entry(c.id.clone()).or_insert(now_ts);
            let duration_secs = now_ts.saturating_sub(first_seen).max(0) as u64;
            next_active.push(ConnectionRecord {
                id: c.id,
                host,
                destination_ip: c.metadata.destination_ip,
                destination_port: c.metadata.destination_port,
                network: c.metadata.network.to_ascii_uppercase(),
                process_name: proc_name,
                rule: c.rule,
                rule_payload: c.rule_payload,
                chains: c.chains,
                exit_node,
                disposition: disp,
                upload_bytes: c.upload,
                download_bytes: c.download,
                started_at: c.start,
                duration_secs,
                active: true,
                geo,
            });
        }

        // Move vanished active connections into bounded recent_closed ring.
        for prev in self.active_conns.drain(..) {
            if !active_id_set.contains(&prev.id) {
                let mut closed = prev;
                closed.active = false;
                self.first_seen_ts.remove(&closed.id);
                if self.recent_closed.len() >= MAX_RECENT_CONNECTIONS {
                    self.recent_closed.pop_front();
                }
                self.recent_closed.push_back(closed);
            }
        }
        self.active_conns = next_active;
        self.totals.proxy_bytes = self.totals.proxy_bytes.max(proxy_bytes_sum);
        self.totals.direct_bytes = self.totals.direct_bytes.max(direct_bytes_sum);

        let total_bps = self.upload_bps.saturating_add(self.download_bps);
        let (proxy_bps, direct_bps) = match total_bps
            .saturating_mul(proxy_bytes_sum)
            .checked_div(proxy_bytes_sum.saturating_add(direct_bytes_sum))
        {
            Some(p) => (p, total_bps.saturating_sub(p)),
            None => (total_bps, 0),
        };

        if self.series.len() >= MAX_SERIES_POINTS {
            self.series.pop_front();
        }
        self.series.push_back(RateSample {
            ts: now_ts,
            upload_bps: self.upload_bps,
            download_bps: self.download_bps,
            proxy_bps,
            direct_bps,
        });
    }

    pub fn snapshot(&self) -> TelemetrySnapshot {
        let mut combined = self.active_conns.clone();
        for c in self.recent_closed.iter().rev().take(120) {
            combined.push(c.clone());
        }

        // Build honest 2D/3D GeoMap nodes & arcs from observed active+recent connections.
        let mut nodes_map: BTreeMap<String, GeoPoint> = BTreeMap::new();
        nodes_map.insert(self.client_origin.id.clone(), self.client_origin.clone());
        let mut arc_acc: BTreeMap<(String, String), GeoMapArc> = BTreeMap::new();

        for conn in &combined {
            if conn.disposition == Disposition::Reject {
                continue;
            }
            if let Some(target_geo) = &conn.geo {
                if target_geo.id == self.client_origin.id {
                    continue;
                }
                nodes_map
                    .entry(target_geo.id.clone())
                    .or_insert_with(|| target_geo.clone());
                let key = (target_geo.id.clone(), format!("{:?}", conn.disposition));
                let entry = arc_acc.entry(key).or_insert_with(|| GeoMapArc {
                    id: format!(
                        "{}->{}-{:?}",
                        self.client_origin.id, target_geo.id, conn.disposition
                    ),
                    from_id: self.client_origin.id.clone(),
                    to_id: target_geo.id.clone(),
                    disposition: conn.disposition,
                    bytes: 0,
                    active_connections: 0,
                    label: if conn.disposition == Disposition::Proxy {
                        format!("PROXY · {}", conn.exit_node)
                    } else {
                        format!("DIRECT · {}", target_geo.label)
                    },
                });
                entry.bytes = entry
                    .bytes
                    .saturating_add(conn.upload_bytes.saturating_add(conn.download_bytes));
                if conn.active {
                    entry.active_connections += 1;
                }
            }
        }

        let tcp_connections = self
            .active_conns
            .iter()
            .filter(|c| c.network.eq_ignore_ascii_case("TCP"))
            .count();
        let udp_connections = self
            .active_conns
            .iter()
            .filter(|c| c.network.eq_ignore_ascii_case("UDP"))
            .count();
        let total_requests = self
            .totals
            .proxy_connections
            .saturating_add(self.totals.direct_connections)
            .saturating_add(self.totals.reject_connections);
        let recent_requests: Vec<ConnectionRecord> =
            self.recent_closed.iter().rev().take(200).cloned().collect();
        let dns_queries: Vec<DnsQueryRecord> =
            self.dns_queries.iter().rev().take(200).cloned().collect();

        TelemetrySnapshot {
            upload_bps: self.upload_bps,
            download_bps: self.download_bps,
            peak_upload_bps: self.peak_upload_bps,
            peak_download_bps: self.peak_download_bps,
            upload_total_bytes: self.last_upload_total,
            download_total_bytes: self.last_download_total,
            active_connections: self.active_conns.len(),
            tcp_connections,
            udp_connections,
            total_requests,
            dns_queries_total: self.dns_queries_total,
            totals: self.totals.clone(),
            series: self.series.iter().cloned().collect(),
            connections: combined,
            recent_requests,
            dns_queries,
            geo_map: GeoMapSnapshot {
                client_origin: self.client_origin.clone(),
                nodes: nodes_map.into_values().collect(),
                arcs: arc_acc.into_values().collect(),
            },
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::engine::MihomoConnMeta;

    #[test]
    fn tracks_proxy_direct_and_reject_dispositions_honestly() {
        let mut tc = TelemetryCollector::new();
        let resolver = geoip::GeoIpResolver::default();
        tc.ingest_mihomo_snapshot(
            1000,
            MihomoConnectionsResponse {
                upload_total: 10_000,
                download_total: 50_000,
                connections: vec![
                    MihomoConnection {
                        id: "c1".into(),
                        upload: 2000,
                        download: 30_000,
                        start: "2026-12-25T00:00:00Z".into(),
                        chains: vec!["Bay 94 Hysteria2".into(), "PROXY".into()],
                        rule: "MATCH".into(),
                        rule_payload: "".into(),
                        metadata: MihomoConnMeta {
                            network: "tcp".into(),
                            host: "github.com".into(),
                            destination_ip: "140.82.114.4".into(),
                            destination_port: "443".into(),
                            ..Default::default()
                        },
                    },
                    MihomoConnection {
                        id: "c2".into(),
                        upload: 500,
                        download: 5000,
                        start: "2026-12-25T00:00:01Z".into(),
                        chains: vec!["DIRECT".into(), "CN".into()],
                        rule: "RULE-SET".into(),
                        rule_payload: "cn-domain".into(),
                        metadata: MihomoConnMeta {
                            network: "tcp".into(),
                            host: "www.baidu.com".into(),
                            destination_ip: "110.242.68.3".into(),
                            destination_port: "443".into(),
                            ..Default::default()
                        },
                    },
                    MihomoConnection {
                        id: "c3".into(),
                        upload: 0,
                        download: 0,
                        start: "2026-12-25T00:00:02Z".into(),
                        chains: vec!["REJECT".into()],
                        rule: "DOMAIN-SUFFIX".into(),
                        rule_payload: "ads.example.invalid".into(),
                        metadata: MihomoConnMeta {
                            network: "tcp".into(),
                            host: "ads.example.invalid".into(),
                            destination_ip: "".into(),
                            destination_port: "443".into(),
                            ..Default::default()
                        },
                    },
                ],
            },
            &resolver,
            true,
        );

        let snap = tc.snapshot();
        assert_eq!(snap.active_connections, 3);
        assert_eq!(snap.dns_queries_total, 3);
        assert_eq!(snap.totals.proxy_connections, 1);
        assert_eq!(snap.totals.direct_connections, 1);
        assert_eq!(snap.totals.reject_connections, 1);
        assert!(
            snap.geo_map
                .arcs
                .iter()
                .any(|a| a.disposition == Disposition::Proxy)
        );
    }
}
