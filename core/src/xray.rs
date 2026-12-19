use percent_encoding::{utf8_percent_encode, NON_ALPHANUMERIC};
use serde_json::Value;

pub(crate) fn link(out: &Value, name: &str) -> Option<String> {
    let settings = &out["settings"];
    let stream = &out["streamSettings"];
    let hy = &stream["hysteriaSettings"];
    let tls = &stream["tlsSettings"];
    if settings["version"] != 2
        || hy["version"] != 2
        || stream["security"] != "tls"
        || stream["network"] != "hysteria"
        || !out["proxySettings"].is_null()
        || !stream["sockopt"]["dialerProxy"].is_null()
        || tls.get("pinnedPeerCertificateChainSha256").is_some()
        || tls.get("pinnedPeerCertificatePublicKeySha256").is_some()
        || tls.get("echConfigList").is_some()
    {
        return None;
    }
    let host = settings["address"].as_str()?;
    let host = match host.parse::<std::net::Ipv6Addr>() {
        Ok(ip) => format!("[{ip}]"),
        Err(_)
            if !host.is_empty()
                && host
                    .bytes()
                    .all(|c| c.is_ascii_alphanumeric() || b".-_".contains(&c)) =>
        {
            host.to_owned()
        }
        _ => return None,
    };
    let port = u16::try_from(settings["port"].as_u64()?).ok()?;
    if port == 0 {
        return None;
    }
    let auth = utf8_percent_encode(hy["auth"].as_str()?, NON_ALPHANUMERIC);
    let mut query = url::form_urlencoded::Serializer::new(String::new());
    if let Some(sni) = tls["serverName"].as_str() {
        query.append_pair("sni", sni);
    }
    let mask = &stream["finalmask"];
    if let Some(udp) = mask.get("udp") {
        match udp.as_array()?.as_slice() {
            [] => (),
            [m] if m["type"] == "salamander" || m["type"] == "gecko" => {
                // In the Xray feed the packet-sized variant of Salamander is
                // published as Gecko in the corresponding Mihomo profile.
                let mask = if m["type"] == "gecko" || !m["settings"]["packetSize"].is_null() {
                    "gecko"
                } else {
                    "salamander"
                };
                let password = m["settings"]["password"]
                    .as_str()
                    .filter(|s| !s.is_empty())?;
                query
                    .append_pair("obfs", mask)
                    .append_pair("obfs-password", password);
            }
            _ => return None,
        }
    }
    let label = utf8_percent_encode(name, NON_ALPHANUMERIC);
    let query = query.finish();
    Some(format!("hysteria2://{auth}@{host}:{port}?{query}#{label}"))
}
