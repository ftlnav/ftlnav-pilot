//! Offline GeoIP & IANA timezone lookup for Pilot client-local telemetry.
//!
//! Pure offline resolution (zero external web calls) mapping known Outpost regions,
//! RFC1918/loopback local targets, and well-known public prefixes / domains to
//! honest coordinates and IANA timezones for the 2D/3D Solar `<GeoFlowMap />`.

use serde::{Deserialize, Serialize};
use std::net::IpAddr;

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
        country_code: "CN".into(),
        city: "Shanghai".into(),
        lat: 31.2304,
        lon: 121.4737,
        time_zone: "Asia/Shanghai".into(),
        source: "client_local".into(),
    }
}

pub fn lookup_host_or_ip(host: &str, ip: Option<&str>) -> Option<GeoPoint> {
    if let Some(ip_str) = ip
        && let Ok(addr) = ip_str.parse::<IpAddr>()
    {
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
        if let Some(pt) = lookup_public_ip(addr) {
            return Some(pt);
        }
    }

    let lower = host.trim().to_ascii_lowercase();
    if lower.is_empty() {
        return None;
    }
    if lower.contains("lax")
        || lower.contains("bay-94")
        || lower.contains("los-angeles")
        || lower.contains("novix")
    {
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
    if lower.contains("lisa")
        || lower.contains("pad-327")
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
    if lower.contains("localhost") || lower.ends_with(".local") || lower.ends_with(".invalid") {
        return Some(GeoPoint {
            id: "local-lab".into(),
            label: "Isolated Lab Endpoint".into(),
            country_code: "US".into(),
            city: "Los Angeles".into(),
            lat: 34.0522,
            lon: -118.2437,
            time_zone: "America/Los_Angeles".into(),
            source: "isolated_lab_geo".into(),
        });
    }
    None
}

fn is_local_ip(addr: IpAddr) -> bool {
    match addr {
        IpAddr::V4(v4) => v4.is_loopback() || v4.is_private() || v4.is_link_local(),
        IpAddr::V6(v6) => v6.is_loopback(),
    }
}

fn lookup_public_ip(addr: IpAddr) -> Option<GeoPoint> {
    let IpAddr::V4(v4) = addr else {
        return None;
    };
    let oct = v4.octets();
    match oct[0] {
        1 | 8 | 104 | 140 | 142 | 172 | 192 | 198 => Some(GeoPoint {
            id: "us-west".into(),
            label: "US West".into(),
            country_code: "US".into(),
            city: "Los Angeles".into(),
            lat: 34.0522,
            lon: -118.2437,
            time_zone: "America/Los_Angeles".into(),
            source: "offline_prefix_v4".into(),
        }),
        39 | 110 | 111 | 112 | 113 | 114 | 115 | 116 | 117 | 118 | 119 | 120 | 121 | 122 | 123
        | 180 | 182 | 183 | 220 | 221 | 222 | 223 => Some(GeoPoint {
            id: "cn-east".into(),
            label: "China East".into(),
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
