//! Persistent local traffic ledger (`009-I`).
//!
//! Stores 30 days of hourly traffic rollups (by process, exit node, and host)
//! atomically inside `PrivateStore` (`traffic-ledger.json`), tracking per-connection
//! byte deltas so every byte is accounted once and only once across polls.

use crate::storage::PrivateStore;
use crate::telemetry::{ConnectionRecord, Disposition};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

const LEDGER_FILE: &str = "traffic-ledger.json";
const MAX_RETENTION_HOURS: i64 = 30 * 24;
const MAX_ENTITIES_PER_HOUR: usize = 64;

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct HourBucket {
    pub hour_ts: i64,
    pub upload_bytes: u64,
    pub download_bytes: u64,
    pub proxy_bytes: u64,
    pub direct_bytes: u64,
    #[serde(default)]
    pub by_process: BTreeMap<String, (u64, u64)>,
    #[serde(default)]
    pub by_node: BTreeMap<String, (u64, u64)>,
    #[serde(default)]
    pub by_host: BTreeMap<String, (u64, u64)>,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
struct PersistedLedger {
    #[serde(default)]
    buckets: BTreeMap<i64, HourBucket>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct LedgerEntityRow {
    pub name: String,
    pub upload_bytes: u64,
    pub download_bytes: u64,
    pub total_bytes: u64,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct LedgerHourPoint {
    pub hour_ts: i64,
    pub upload_bytes: u64,
    pub download_bytes: u64,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct LedgerSummary {
    pub window: String,
    pub total_upload_bytes: u64,
    pub total_download_bytes: u64,
    pub proxy_bytes: u64,
    pub direct_bytes: u64,
    pub top_processes: Vec<LedgerEntityRow>,
    pub top_nodes: Vec<LedgerEntityRow>,
    pub top_hosts: Vec<LedgerEntityRow>,
    pub hourly_series: Vec<LedgerHourPoint>,
}

pub struct TrafficLedger {
    data: PersistedLedger,
    conn_watermarks: BTreeMap<String, (u64, u64)>,
    dirty: bool,
    last_flush_ts: i64,
}

impl TrafficLedger {
    pub fn open(store: &PrivateStore) -> Self {
        let data = store
            .read_json::<PersistedLedger>(LEDGER_FILE)
            .ok()
            .flatten()
            .unwrap_or_default();
        Self {
            data,
            conn_watermarks: BTreeMap::new(),
            dirty: false,
            last_flush_ts: 0,
        }
    }

    pub fn ingest_connections(&mut self, now_ts: i64, conns: &[ConnectionRecord]) {
        let hour_ts = now_ts - (now_ts % 3600);
        let mut live_ids = std::collections::BTreeSet::new();

        for c in conns {
            if c.id.is_empty() {
                continue;
            }
            live_ids.insert(c.id.clone());
            let (prev_up, prev_down) = self.conn_watermarks.get(&c.id).copied().unwrap_or((0, 0));
            let du = c.upload_bytes.saturating_sub(prev_up);
            let dd = c.download_bytes.saturating_sub(prev_down);
            self.conn_watermarks
                .insert(c.id.clone(), (c.upload_bytes, c.download_bytes));
            if du == 0 && dd == 0 {
                continue;
            }
            let bucket = self
                .data
                .buckets
                .entry(hour_ts)
                .or_insert_with(|| HourBucket {
                    hour_ts,
                    ..Default::default()
                });
            bucket.upload_bytes = bucket.upload_bytes.saturating_add(du);
            bucket.download_bytes = bucket.download_bytes.saturating_add(dd);
            match c.disposition {
                Disposition::Proxy => {
                    bucket.proxy_bytes = bucket.proxy_bytes.saturating_add(du + dd);
                }
                Disposition::Direct => {
                    bucket.direct_bytes = bucket.direct_bytes.saturating_add(du + dd);
                }
                Disposition::Reject => {}
            }

            let proc_name = if c.process_name.trim().is_empty() {
                "system".to_string()
            } else {
                c.process_name.trim().to_string()
            };
            add_capped(&mut bucket.by_process, proc_name, du, dd);

            let node_name = if c.exit_node.trim().is_empty() {
                "DIRECT".to_string()
            } else {
                c.exit_node.trim().to_string()
            };
            add_capped(&mut bucket.by_node, node_name, du, dd);

            if !c.host.trim().is_empty() {
                add_capped(&mut bucket.by_host, c.host.trim().to_string(), du, dd);
            }
            self.dirty = true;
        }

        // Prune closed connections from watermark table so memory stays bounded.
        self.conn_watermarks.retain(|id, _| live_ids.contains(id));

        // Retain strictly the last 30 days.
        let cutoff = hour_ts - MAX_RETENTION_HOURS * 3600;
        let old_len = self.data.buckets.len();
        self.data.buckets.retain(|&ts, _| ts >= cutoff);
        if self.data.buckets.len() != old_len {
            self.dirty = true;
        }
    }

    pub fn maybe_flush(&mut self, store: &PrivateStore, now_ts: i64, force: bool) {
        if !self.dirty {
            return;
        }
        if !force && now_ts - self.last_flush_ts < 25 {
            return;
        }
        if store.write_json(LEDGER_FILE, &self.data).is_ok() {
            self.dirty = false;
            self.last_flush_ts = now_ts;
        }
    }

    pub fn clear(&mut self, store: &PrivateStore) {
        self.data.buckets.clear();
        self.conn_watermarks.clear();
        self.dirty = false;
        let _ = store.write_json(LEDGER_FILE, &self.data);
    }

    pub fn query(&self, now_ts: i64, window: &str) -> LedgerSummary {
        let cutoff = match window {
            "today" => now_ts - (now_ts % 86400),
            "7d" => now_ts - 7 * 86400,
            _ => now_ts - 30 * 86400,
        };
        let mut total_up = 0u64;
        let mut total_down = 0u64;
        let mut proxy_bytes = 0u64;
        let mut direct_bytes = 0u64;
        let mut procs: BTreeMap<String, (u64, u64)> = BTreeMap::new();
        let mut nodes: BTreeMap<String, (u64, u64)> = BTreeMap::new();
        let mut hosts: BTreeMap<String, (u64, u64)> = BTreeMap::new();
        let mut series = Vec::new();

        for (&ts, b) in self.data.buckets.range(cutoff..) {
            total_up = total_up.saturating_add(b.upload_bytes);
            total_down = total_down.saturating_add(b.download_bytes);
            proxy_bytes = proxy_bytes.saturating_add(b.proxy_bytes);
            direct_bytes = direct_bytes.saturating_add(b.direct_bytes);
            series.push(LedgerHourPoint {
                hour_ts: ts,
                upload_bytes: b.upload_bytes,
                download_bytes: b.download_bytes,
            });
            for (k, &(u, d)) in &b.by_process {
                let e = procs.entry(k.clone()).or_insert((0, 0));
                e.0 = e.0.saturating_add(u);
                e.1 = e.1.saturating_add(d);
            }
            for (k, &(u, d)) in &b.by_node {
                let e = nodes.entry(k.clone()).or_insert((0, 0));
                e.0 = e.0.saturating_add(u);
                e.1 = e.1.saturating_add(d);
            }
            for (k, &(u, d)) in &b.by_host {
                let e = hosts.entry(k.clone()).or_insert((0, 0));
                e.0 = e.0.saturating_add(u);
                e.1 = e.1.saturating_add(d);
            }
        }

        LedgerSummary {
            window: window.to_string(),
            total_upload_bytes: total_up,
            total_download_bytes: total_down,
            proxy_bytes,
            direct_bytes,
            top_processes: top_rows(procs, 12),
            top_nodes: top_rows(nodes, 12),
            top_hosts: top_rows(hosts, 15),
            hourly_series: series,
        }
    }
}

fn add_capped(map: &mut BTreeMap<String, (u64, u64)>, key: String, du: u64, dd: u64) {
    if let Some(entry) = map.get_mut(&key) {
        entry.0 = entry.0.saturating_add(du);
        entry.1 = entry.1.saturating_add(dd);
        return;
    }
    if map.len() < MAX_ENTITIES_PER_HOUR {
        map.insert(key, (du, dd));
    } else {
        let entry = map.entry("(other)".to_string()).or_insert((0, 0));
        entry.0 = entry.0.saturating_add(du);
        entry.1 = entry.1.saturating_add(dd);
    }
}

fn top_rows(map: BTreeMap<String, (u64, u64)>, limit: usize) -> Vec<LedgerEntityRow> {
    let mut rows: Vec<LedgerEntityRow> = map
        .into_iter()
        .map(|(name, (u, d))| LedgerEntityRow {
            name,
            upload_bytes: u,
            download_bytes: d,
            total_bytes: u.saturating_add(d),
        })
        .collect();
    rows.sort_by(|a, b| b.total_bytes.cmp(&a.total_bytes));
    rows.truncate(limit);
    rows
}

#[cfg(test)]
mod tests {
    use super::*;
    use uuid::Uuid;

    fn sample_conn(id: &str, proc_name: &str, host: &str, up: u64, down: u64) -> ConnectionRecord {
        ConnectionRecord {
            id: id.into(),
            host: host.into(),
            destination_ip: "1.1.1.1".into(),
            destination_port: "443".into(),
            network: "tcp".into(),
            process_name: proc_name.into(),
            rule: "MATCH".into(),
            rule_payload: String::new(),
            chains: vec!["Bay 94 Hysteria2".into()],
            exit_node: "Bay 94 Hysteria2".into(),
            disposition: Disposition::Proxy,
            upload_bytes: up,
            download_bytes: down,
            started_at: String::new(),
            duration_secs: 5,
            active: true,
            geo: None,
        }
    }

    #[test]
    fn accounts_exact_deltas_and_persists_across_reopen() {
        let dir = std::env::temp_dir().join(format!("pilot-ledger-{}", Uuid::new_v4()));
        let store = PrivateStore::open(dir.clone()).unwrap();
        let now = 1_767_000_000;
        let mut ledger = TrafficLedger::open(&store);

        ledger.ingest_connections(now, &[sample_conn("c1", "msedge.exe", "github.com", 1000, 4000)]);
        // Second poll for same connection with updated totals: MUST count delta (+500, +1000), not double-count!
        ledger.ingest_connections(now + 2, &[sample_conn("c1", "msedge.exe", "github.com", 1500, 5000)]);
        ledger.maybe_flush(&store, now + 2, true);

        let reopened = TrafficLedger::open(&store);
        let summary = reopened.query(now + 5, "today");
        assert_eq!(summary.total_upload_bytes, 1500);
        assert_eq!(summary.total_download_bytes, 5000);
        assert_eq!(summary.proxy_bytes, 6500);
        assert_eq!(summary.top_processes[0].name, "msedge.exe");
        assert_eq!(summary.top_hosts[0].name, "github.com");

        let _ = std::fs::remove_dir_all(&dir);
    }
}
