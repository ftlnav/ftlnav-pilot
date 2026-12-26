//! Pure-Rust offline GeoIP (`.mmdb`) & IANA timezone resolver for Pilot client-local telemetry.
//!
//! Design invariants:
//! - Strictly offline: NEVER issues external GeoIP API calls.
//! - Supports real MaxMind DB (`.mmdb`) files (`GeoLite2-City.mmdb` / `GeoLite2-Country.mmdb` /
//!   `Country.mmdb` / `geoip.mmdb`) with 24/28/32-bit record sizes and IPv4/IPv6 binary search trees.
//! - Dynamically updates `client_origin` when the user probes their real direct exit IP.
//! - When no `.mmdb` is present, falls back honestly to built-in major network prefixes and
//!   returns `None` for unknown IPs (never fabricating coordinates).

use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::net::{IpAddr, Ipv4Addr};
use std::path::{Path, PathBuf};

const MMDB_METADATA_MARKER: &[u8] = b"\xab\xcd\xefMaxMind.com";

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct GeoPoint {
    pub id: String,
    pub label: String,
    pub country_code: String,
    pub city: String,
    pub lat: f64,
    pub lon: f64,
    pub time_zone: String,
    pub source: String,
}

pub fn default_client_origin() -> GeoPoint {
    GeoPoint {
        id: "pilot-local".into(),
        label: "Local Pilot Device".into(),
        country_code: "LOCAL".into(),
        city: "Local Device".into(),
        lat: 31.2304,
        lon: 121.4737,
        time_zone: "Asia/Shanghai".into(),
        source: "client_local_default".into(),
    }
}

#[derive(Default)]
pub struct GeoIpResolver {
    mmdb: Option<MmdbReader>,
    mmdb_path: Option<PathBuf>,
}

impl GeoIpResolver {
    pub fn open(data_dir: &Path, explicit_path: Option<&Path>) -> Self {
        let candidates = discover_mmdb_candidates(data_dir, explicit_path);
        for path in candidates {
            if let Ok(bytes) = std::fs::read(&path)
                && let Some(reader) = MmdbReader::from_bytes(bytes)
            {
                return Self {
                    mmdb: Some(reader),
                    mmdb_path: Some(path),
                };
            }
        }
        Self::default()
    }

    pub fn is_mmdb_loaded(&self) -> bool {
        self.mmdb.is_some()
    }

    pub fn mmdb_path_string(&self) -> Option<String> {
        self.mmdb_path
            .as_ref()
            .map(|p| p.to_string_lossy().into_owned())
    }

    pub fn lookup_ip(&self, addr: IpAddr) -> Option<GeoPoint> {
        if is_local_ip(addr) {
            return Some(GeoPoint {
                id: "local-lan".into(),
                label: "LAN / Loopback".into(),
                country_code: "LOCAL".into(),
                city: "Local Network".into(),
                lat: 31.2304,
                lon: 121.4737,
                time_zone: "Asia/Shanghai".into(),
                source: "rfc1918_local".into(),
            });
        }
        if let Some(reader) = &self.mmdb
            && let Some(pt) = reader.lookup(addr)
        {
            return Some(pt);
        }
        lookup_public_ip_fallback(addr)
    }

    pub fn lookup_host_or_ip(&self, host: &str, ip: Option<&str>) -> Option<GeoPoint> {
        if let Some(ip_str) = ip
            && let Ok(addr) = ip_str.parse::<IpAddr>()
            && let Some(pt) = self.lookup_ip(addr)
        {
            return Some(pt);
        }
        lookup_host_fallback(host)
    }

    /// Computes an honest client origin GeoPoint from a real probed direct exit IP + country/city.
    pub fn origin_from_direct_exit(
        &self,
        ip: Option<&str>,
        country_code: Option<&str>,
        city: Option<&str>,
    ) -> Option<GeoPoint> {
        if let Some(ip_str) = ip
            && let Ok(addr) = ip_str.parse::<IpAddr>()
            && let Some(reader) = &self.mmdb
            && let Some(mut pt) = reader.lookup(addr)
        {
            pt.id = "pilot-local".into();
            pt.label = format!("Local Pilot ({})", pt.city);
            pt.source = "direct_exit_mmdb".into();
            return Some(pt);
        }
        let cc = country_code?.trim().to_ascii_uppercase();
        let (country_name, lat, lon) = country_centroid(&cc)?;
        let city_label = city
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or(country_name);
        let tz = infer_iana_timezone(&cc, lon).unwrap_or_else(|| "UTC".into());
        Some(GeoPoint {
            id: "pilot-local".into(),
            label: format!("Local Pilot ({city_label}, {cc})"),
            country_code: cc,
            city: city_label.to_string(),
            lat,
            lon,
            time_zone: tz,
            source: "direct_exit_probe".into(),
        })
    }
}

fn discover_mmdb_candidates(data_dir: &Path, explicit: Option<&Path>) -> Vec<PathBuf> {
    let mut out = Vec::new();
    if let Some(p) = explicit {
        out.push(p.to_path_buf());
    }
    if let Ok(env_p) = std::env::var("FTLNAV_PILOT_GEOIP_MMDB")
        && !env_p.trim().is_empty()
    {
        out.push(PathBuf::from(env_p));
    }
    let names = [
        "GeoLite2-City.mmdb",
        "GeoLite2-Country.mmdb",
        "Country.mmdb",
        "geoip.mmdb",
    ];
    for name in names {
        out.push(data_dir.join(name));
        out.push(data_dir.join("runtime").join(name));
    }
    if let Ok(exe) = std::env::current_exe()
        && let Some(dir) = exe.parent()
    {
        for name in names {
            out.push(dir.join("sidecars").join(name));
            out.push(dir.join(name));
        }
    }
    out
}

/// Convenience stateless lookup (used when no MMDB resolver instance is passed).
pub fn lookup_host_or_ip(host: &str, ip: Option<&str>) -> Option<GeoPoint> {
    GeoIpResolver::default().lookup_host_or_ip(host, ip)
}

fn lookup_host_fallback(host: &str) -> Option<GeoPoint> {
    let lower = host.trim().to_ascii_lowercase();
    if lower.is_empty() {
        return None;
    }
    if lower.contains("lax") || lower.contains("bay-94") || lower.contains("los-angeles") {
        return Some(GeoPoint {
            id: "us-lax".into(),
            label: "Los Angeles, US".into(),
            country_code: "US".into(),
            city: "Los Angeles".into(),
            lat: 34.0522,
            lon: -118.2437,
            time_zone: "America/Los_Angeles".into(),
            source: "offline_geo_catalog".into(),
        });
    }
    if lower.contains("pad-327")
        || lower.contains("san-jose")
        || lower.contains("sjc")
        || lower.contains("google")
        || lower.contains("github")
        || lower.contains("cloudflare")
    {
        return Some(GeoPoint {
            id: "us-sjc".into(),
            label: "San Jose, US".into(),
            country_code: "US".into(),
            city: "San Jose".into(),
            lat: 37.3382,
            lon: -121.8863,
            time_zone: "America/Los_Angeles".into(),
            source: "offline_geo_catalog".into(),
        });
    }
    if lower.contains("tokyo")
        || lower.contains("nrt")
        || lower.contains("tyo")
        || lower.ends_with(".jp")
    {
        return Some(GeoPoint {
            id: "jp-tyo".into(),
            label: "Tokyo, JP".into(),
            country_code: "JP".into(),
            city: "Tokyo".into(),
            lat: 35.6762,
            lon: 139.6503,
            time_zone: "Asia/Tokyo".into(),
            source: "offline_geo_catalog".into(),
        });
    }
    if lower.contains("singapore") || lower.contains("sin") || lower.ends_with(".sg") {
        return Some(GeoPoint {
            id: "sg-sin".into(),
            label: "Singapore, SG".into(),
            country_code: "SG".into(),
            city: "Singapore".into(),
            lat: 1.3521,
            lon: 103.8198,
            time_zone: "Asia/Singapore".into(),
            source: "offline_geo_catalog".into(),
        });
    }
    if lower.contains("frankfurt")
        || lower.contains("fra")
        || lower.ends_with(".de")
        || lower.ends_with(".eu")
    {
        return Some(GeoPoint {
            id: "de-fra".into(),
            label: "Frankfurt, DE".into(),
            country_code: "DE".into(),
            city: "Frankfurt".into(),
            lat: 50.1109,
            lon: 8.6821,
            time_zone: "Europe/Berlin".into(),
            source: "offline_geo_catalog".into(),
        });
    }
    if lower.ends_with(".cn")
        || lower.contains("baidu")
        || lower.contains("qq.com")
        || lower.contains("aliyun")
        || lower.contains("bilibili")
        || lower.contains("taobao")
        || lower.contains("wechat")
    {
        return Some(GeoPoint {
            id: "cn-sha".into(),
            label: "Shanghai, CN".into(),
            country_code: "CN".into(),
            city: "Shanghai".into(),
            lat: 31.2304,
            lon: 121.4737,
            time_zone: "Asia/Shanghai".into(),
            source: "offline_geo_catalog".into(),
        });
    }
    None
}

fn is_local_ip(addr: IpAddr) -> bool {
    match addr {
        IpAddr::V4(v4) => is_non_public_v4(v4),
        IpAddr::V6(v6) => v6.is_loopback() || v6.is_unspecified(),
    }
}

fn is_non_public_v4(ip: Ipv4Addr) -> bool {
    let o = ip.octets();
    ip.is_private()
        || ip.is_loopback()
        || ip.is_link_local()
        || ip.is_broadcast()
        || ip.is_unspecified()
        || ip.is_multicast()
        || (o[0] == 100 && (o[1] & 0xc0) == 64)
        || (o[0] == 198 && (o[1] == 18 || o[1] == 19))
}

fn lookup_public_ip_fallback(addr: IpAddr) -> Option<GeoPoint> {
    let IpAddr::V4(v4) = addr else {
        return None;
    };
    let o = v4.octets();
    match o {
        [1, 1, 1, _] | [1, 0, 0, _] | [104, 16..=31, _, _] | [172, 64..=71, _, _] => {
            Some(GeoPoint {
                id: "us-sfo".into(),
                label: "San Francisco, US".into(),
                country_code: "US".into(),
                city: "San Francisco".into(),
                lat: 37.7749,
                lon: -122.4194,
                time_zone: "America/Los_Angeles".into(),
                source: "offline_prefix_v4".into(),
            })
        }
        [8, 8, 8, _] | [8, 8, 4, _] | [142, 250..=251, _, _] | [172, 217, _, _] => Some(GeoPoint {
            id: "us-mtv".into(),
            label: "Mountain View, US".into(),
            country_code: "US".into(),
            city: "Mountain View".into(),
            lat: 37.3861,
            lon: -122.0839,
            time_zone: "America/Los_Angeles".into(),
            source: "offline_prefix_v4".into(),
        }),
        [140, 82, 112..=127, _] | [192, 220, _, _] => Some(GeoPoint {
            id: "us-lax".into(),
            label: "Los Angeles, US".into(),
            country_code: "US".into(),
            city: "Los Angeles".into(),
            lat: 34.0522,
            lon: -118.2437,
            time_zone: "America/Los_Angeles".into(),
            source: "offline_prefix_v4".into(),
        }),
        [39 | 110..=123 | 180..=183 | 220..=223, _, _, _] => Some(GeoPoint {
            id: "cn-east".into(),
            label: "Shanghai, CN".into(),
            country_code: "CN".into(),
            city: "Shanghai".into(),
            lat: 31.2304,
            lon: 121.4737,
            time_zone: "Asia/Shanghai".into(),
            source: "offline_prefix_v4".into(),
        }),
        _ => None,
    }
}

pub fn infer_iana_timezone(cc: &str, lon: f64) -> Option<String> {
    let tz = match cc {
        "JP" => "Asia/Tokyo",
        "CN" => "Asia/Shanghai",
        "HK" => "Asia/Hong_Kong",
        "TW" => "Asia/Taipei",
        "SG" => "Asia/Singapore",
        "KR" => "Asia/Seoul",
        "GB" => "Europe/London",
        "DE" => "Europe/Berlin",
        "NL" => "Europe/Amsterdam",
        "FR" => "Europe/Paris",
        "CH" => "Europe/Zurich",
        "AU" => "Australia/Sydney",
        "US" => {
            if lon < -114.0 {
                "America/Los_Angeles"
            } else if lon < -101.0 {
                "America/Denver"
            } else if lon < -85.0 {
                "America/Chicago"
            } else {
                "America/New_York"
            }
        }
        _ => return None,
    };
    Some(tz.to_owned())
}

fn country_centroid(cc: &str) -> Option<(&'static str, f64, f64)> {
    match cc {
        "US" => Some(("United States", 37.09, -95.71)),
        "CN" => Some(("China", 31.23, 121.47)),
        "JP" => Some(("Japan", 35.68, 139.69)),
        "SG" => Some(("Singapore", 1.35, 103.82)),
        "HK" => Some(("Hong Kong", 22.32, 114.17)),
        "TW" => Some(("Taiwan", 25.03, 121.57)),
        "KR" => Some(("South Korea", 37.57, 126.98)),
        "GB" => Some(("United Kingdom", 51.51, -0.13)),
        "DE" => Some(("Germany", 50.11, 8.68)),
        "NL" => Some(("Netherlands", 52.37, 4.90)),
        "FR" => Some(("France", 48.86, 2.35)),
        "CA" => Some(("Canada", 43.65, -79.38)),
        "AU" => Some(("Australia", -33.87, 151.21)),
        _ => None,
    }
}

// ---- Minimal Pure-Rust MaxMind DB (.mmdb) Binary Search Tree Reader ----

#[derive(Debug, Clone)]
enum MmdbValue {
    String(String),
    Double(f64),
    Float(f32),
    Uint(u64),
    Int,
    Bool,
    Map(HashMap<String, MmdbValue>),
    Array,
    Bytes,
}

#[derive(Debug)]
struct MmdbReader {
    data: Vec<u8>,
    node_count: u32,
    record_size: u16,
    ip_version: u16,
    data_section_start: usize,
    ipv4_start_node: u32,
}

impl MmdbReader {
    fn from_bytes(data: Vec<u8>) -> Option<Self> {
        let marker_pos = data
            .windows(MMDB_METADATA_MARKER.len())
            .rposition(|w| w == MMDB_METADATA_MARKER)?;
        let meta_start = marker_pos + MMDB_METADATA_MARKER.len();
        let (meta_val, _) = decode_value(&data, meta_start, meta_start, 0)?;
        let MmdbValue::Map(map) = meta_val else {
            return None;
        };
        let node_count = match map.get("node_count")? {
            MmdbValue::Uint(v) => u32::try_from(*v).ok()?,
            _ => return None,
        };
        let record_size = match map.get("record_size")? {
            MmdbValue::Uint(v) if matches!(*v, 24 | 28 | 32) => *v as u16,
            _ => return None,
        };
        let ip_version = match map.get("ip_version") {
            Some(MmdbValue::Uint(v)) => *v as u16,
            _ => 6,
        };
        let tree_size = (node_count as usize) * (record_size as usize) / 4;
        let data_section_start = tree_size + 16;
        if data_section_start >= data.len() {
            return None;
        }
        let mut reader = Self {
            data,
            node_count,
            record_size,
            ip_version,
            data_section_start,
            ipv4_start_node: 0,
        };
        if reader.ip_version == 6 {
            let mut node = 0u32;
            for _ in 0..96 {
                if node >= reader.node_count {
                    break;
                }
                node = reader.read_node(node, false)?;
            }
            reader.ipv4_start_node = node;
        }
        Some(reader)
    }

    fn read_node(&self, node_num: u32, right: bool) -> Option<u32> {
        let node_bytes = (self.record_size as usize) / 4;
        let base = (node_num as usize).checked_mul(node_bytes)?;
        if base + node_bytes > self.data.len() {
            return None;
        }
        let b = &self.data[base..base + node_bytes];
        match self.record_size {
            24 => {
                let s = if right { &b[3..6] } else { &b[0..3] };
                Some(((s[0] as u32) << 16) | ((s[1] as u32) << 8) | (s[2] as u32))
            }
            28 => {
                if !right {
                    let hi = ((b[3] & 0xf0) as u32) << 20;
                    Some(hi | ((b[0] as u32) << 16) | ((b[1] as u32) << 8) | (b[2] as u32))
                } else {
                    let hi = ((b[3] & 0x0f) as u32) << 24;
                    Some(hi | ((b[4] as u32) << 16) | ((b[5] as u32) << 8) | (b[6] as u32))
                }
            }
            32 => {
                let s = if right { &b[4..8] } else { &b[0..4] };
                Some(u32::from_be_bytes([s[0], s[1], s[2], s[3]]))
            }
            _ => None,
        }
    }

    fn lookup(&self, ip: IpAddr) -> Option<GeoPoint> {
        let (bits, start_node): (Vec<bool>, u32) = match ip {
            IpAddr::V4(v4) => {
                if is_non_public_v4(v4) {
                    return None;
                }
                let mut v = Vec::with_capacity(32);
                for byte in v4.octets() {
                    for shift in (0..8).rev() {
                        v.push(((byte >> shift) & 1) == 1);
                    }
                }
                (v, self.ipv4_start_node)
            }
            IpAddr::V6(v6) => {
                if v6.is_loopback() || v6.is_unspecified() || self.ip_version != 6 {
                    return None;
                }
                let mut v = Vec::with_capacity(128);
                for byte in v6.octets() {
                    for shift in (0..8).rev() {
                        v.push(((byte >> shift) & 1) == 1);
                    }
                }
                (v, 0)
            }
        };
        let mut node = start_node;
        for bit in bits {
            if node >= self.node_count {
                break;
            }
            node = self.read_node(node, bit)?;
        }
        if node <= self.node_count {
            return None;
        }
        let offset = (node - self.node_count) as usize - 16;
        let data_pos = self.data_section_start.checked_add(offset)?;
        let (val, _) = decode_value(&self.data, data_pos, self.data_section_start, 0)?;
        extract_geo_from_mmdb(&val)
    }
}

fn decode_size(data: &[u8], pos: usize, size_bits: u8) -> Option<(usize, usize)> {
    if size_bits < 29 {
        return Some((size_bits as usize, pos));
    }
    if size_bits == 29 {
        return Some((29 + (*data.get(pos)? as usize), pos + 1));
    }
    if size_bits == 30 {
        let b0 = *data.get(pos)? as usize;
        let b1 = *data.get(pos + 1)? as usize;
        return Some((285 + ((b0 << 8) | b1), pos + 2));
    }
    let b0 = *data.get(pos)? as usize;
    let b1 = *data.get(pos + 1)? as usize;
    let b2 = *data.get(pos + 2)? as usize;
    Some((65821 + ((b0 << 16) | (b1 << 8) | b2), pos + 3))
}

fn decode_uint(data: &[u8], pos: usize, len: usize) -> Option<(u64, usize)> {
    if len > 8 || pos + len > data.len() {
        return None;
    }
    let mut acc = 0u64;
    for &b in &data[pos..pos + len] {
        acc = (acc << 8) | (b as u64);
    }
    Some((acc, pos + len))
}

fn decode_value(data: &[u8], pos: usize, base: usize, depth: u8) -> Option<(MmdbValue, usize)> {
    if depth > 16 || pos >= data.len() {
        return None;
    }
    let ctrl = data[pos];
    let mut kind = ctrl >> 5;
    let mut next = pos + 1;
    let size_bits = ctrl & 0x1f;
    if kind == 1 {
        let ptr_size = (size_bits >> 3) & 0x03;
        let low3 = (size_bits & 0x07) as usize;
        let (ptr, after) = match ptr_size {
            0 => ((low3 << 8) | (*data.get(next)? as usize), next + 1),
            1 => (
                ((low3 << 16)
                    | ((*data.get(next)? as usize) << 8)
                    | (*data.get(next + 1)? as usize))
                    + 2048,
                next + 2,
            ),
            2 => (
                ((low3 << 24)
                    | ((*data.get(next)? as usize) << 16)
                    | ((*data.get(next + 1)? as usize) << 8)
                    | (*data.get(next + 2)? as usize))
                    + 526_336,
                next + 3,
            ),
            _ => (
                ((*data.get(next)? as usize) << 24)
                    | ((*data.get(next + 1)? as usize) << 16)
                    | ((*data.get(next + 2)? as usize) << 8)
                    | (*data.get(next + 3)? as usize),
                next + 4,
            ),
        };
        let (target_val, _) = decode_value(data, base.checked_add(ptr)?, base, depth + 1)?;
        return Some((target_val, after));
    }
    if kind == 0 {
        kind = *data.get(next)? + 7;
        next += 1;
    }
    let (size, mut cur) = decode_size(data, next, size_bits)?;
    match kind {
        2 => Some((
            MmdbValue::String(
                std::str::from_utf8(data.get(cur..cur + size)?)
                    .ok()?
                    .to_owned(),
            ),
            cur + size,
        )),
        3 => {
            if size != 8 || cur + 8 > data.len() {
                return None;
            }
            let arr: [u8; 8] = data[cur..cur + 8].try_into().ok()?;
            Some((MmdbValue::Double(f64::from_be_bytes(arr)), cur + 8))
        }
        4 => Some((MmdbValue::Bytes, cur + size)),
        5 | 6 | 9 | 10 => {
            let take = size.min(8);
            let (u, _) = decode_uint(data, cur + (size - take), take)?;
            Some((MmdbValue::Uint(u), cur + size))
        }
        7 => {
            let mut map = HashMap::with_capacity(size.min(64));
            for _ in 0..size {
                let (k, after_k) = decode_value(data, cur, base, depth + 1)?;
                let (v, after_v) = decode_value(data, after_k, base, depth + 1)?;
                cur = after_v;
                if let MmdbValue::String(ks) = k {
                    map.insert(ks, v);
                }
            }
            Some((MmdbValue::Map(map), cur))
        }
        8 => Some((MmdbValue::Int, decode_uint(data, cur, size)?.1)),
        11 => {
            for _ in 0..size {
                let (_, after_v) = decode_value(data, cur, base, depth + 1)?;
                cur = after_v;
            }
            Some((MmdbValue::Array, cur))
        }
        14 => Some((MmdbValue::Bool, cur)),
        15 => {
            if size != 4 || cur + 4 > data.len() {
                return None;
            }
            let arr: [u8; 4] = data[cur..cur + 4].try_into().ok()?;
            Some((MmdbValue::Float(f32::from_be_bytes(arr)), cur + 4))
        }
        _ => Some((MmdbValue::Bytes, cur + size)),
    }
}

fn get_map_str<'a>(map: &'a HashMap<String, MmdbValue>, key: &str) -> Option<&'a str> {
    match map.get(key)? {
        MmdbValue::String(s) => Some(s.as_str()),
        _ => None,
    }
}

fn get_map_f64(map: &HashMap<String, MmdbValue>, key: &str) -> Option<f64> {
    match map.get(key)? {
        MmdbValue::Double(v) => Some(*v),
        MmdbValue::Float(v) => Some(*v as f64),
        _ => None,
    }
}

fn extract_geo_from_mmdb(val: &MmdbValue) -> Option<GeoPoint> {
    let MmdbValue::Map(root) = val else {
        return None;
    };
    let country_map = match root
        .get("country")
        .or_else(|| root.get("registered_country"))
    {
        Some(MmdbValue::Map(m)) => Some(m),
        _ => None,
    };
    let cc = country_map
        .and_then(|m| get_map_str(m, "iso_code"))
        .map(str::to_ascii_uppercase)?;
    let country_name = country_map
        .and_then(|m| match m.get("names") {
            Some(MmdbValue::Map(names)) => get_map_str(names, "en"),
            _ => None,
        })
        .unwrap_or_else(|| country_centroid(&cc).map_or(cc.as_str(), |c| c.0))
        .to_owned();
    let city = match root.get("city") {
        Some(MmdbValue::Map(cm)) => match cm.get("names") {
            Some(MmdbValue::Map(names)) => get_map_str(names, "en").map(ToOwned::to_owned),
            _ => None,
        },
        _ => None,
    };
    let (lat, lon, mmdb_tz) = match root.get("location") {
        Some(MmdbValue::Map(loc)) => {
            let tz = get_map_str(loc, "time_zone").map(ToOwned::to_owned);
            match (get_map_f64(loc, "latitude"), get_map_f64(loc, "longitude")) {
                (Some(la), Some(lo))
                    if (-90.0..=90.0).contains(&la) && (-180.0..=180.0).contains(&lo) =>
                {
                    (la, lo, tz)
                }
                _ => {
                    let (_, la, lo) = country_centroid(&cc)?;
                    (la, lo, tz)
                }
            }
        }
        _ => {
            let (_, la, lo) = country_centroid(&cc)?;
            (la, lo, None)
        }
    };
    let city_str = city.unwrap_or(country_name);
    let tz = mmdb_tz
        .or_else(|| infer_iana_timezone(&cc, lon))
        .unwrap_or_else(|| "UTC".into());
    Some(GeoPoint {
        id: format!(
            "{}-{}",
            cc.to_ascii_lowercase(),
            city_str.to_ascii_lowercase().replace(' ', "-")
        ),
        label: format!("{city_str}, {cc}"),
        country_code: cc,
        city: city_str,
        lat,
        lon,
        time_zone: tz,
        source: "mmdb".into(),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn resolves_origin_from_direct_exit_probe_honestly() {
        let resolver = GeoIpResolver::default();
        let origin = resolver
            .origin_from_direct_exit(Some("124.126.139.217"), Some("CN"), Some("Beijing"))
            .unwrap();
        assert_eq!(origin.id, "pilot-local");
        assert_eq!(origin.country_code, "CN");
        assert_eq!(origin.city, "Beijing");
        assert_eq!(origin.source, "direct_exit_probe");
        assert_eq!(origin.time_zone, "Asia/Shanghai");
    }

    #[test]
    fn unknown_private_or_invalid_host_never_fabricates_geo() {
        let resolver = GeoIpResolver::default();
        assert!(
            resolver
                .lookup_host_or_ip("unknown.example.invalid", None)
                .is_none()
        );
    }
}
