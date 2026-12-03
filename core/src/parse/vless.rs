use super::common::*;
use crate::error::WispError;
use crate::model::*;

/// vless://uuid@host:port?security=&type=&sni=&flow=...#name
pub fn parse(uri: &str) -> Result<Config, WispError> {
    let (url, explicit_port) = parse_url(uri, "vless")?;
    let q = query_map(&url);

    let uuid = pct_decode(url.username());
    if uuid.is_empty() {
        return Err(WispError::InvalidUri("vless: missing uuid".into()));
    }

    let security = q.get("security").map(String::as_str).unwrap_or("none");
    let mut tls = TlsParams::default();
    match security {
        "tls" | "reality" => {
            tls.enabled = true;
            tls.server_name = q.get("sni").cloned().filter(|s| !s.is_empty());
            tls.insecure = q
                .get("allowInsecure")
                .or_else(|| q.get("allow_insecure"))
                .or_else(|| q.get("insecure"))
                .is_some_and(|v| v == "1" || v.eq_ignore_ascii_case("true"));
            tls.utls_fingerprint = q.get("fp").cloned().filter(|s| !s.is_empty());
            tls.alpn = q
                .get("alpn")
                .map(|v| v.split(',').map(|s| s.trim().to_string()).collect())
                .unwrap_or_default();
            if security == "reality" {
                tls.reality = Some(RealityParams {
                    public_key: q.get("pbk").cloned().ok_or_else(|| {
                        WispError::InvalidUri("vless reality: missing pbk".into())
                    })?,
                    short_id: q.get("sid").cloned().filter(|s| !s.is_empty()),
                });
            }
        }
        _ => {}
    }

    let transport = transport_from_query(&q)?;

    Ok(Config {
        name: fragment_name(&url),
        server: url_host(&url)?,
        port: url_port(explicit_port, None)?,
        raw_uri: uri.to_string(),
        kind: ConfigKind::Vless(VlessConfig {
            uuid,
            flow: q.get("flow").cloned().filter(|s| !s.is_empty()),
            encryption: q.get("encryption").cloned().filter(|s| !s.is_empty()),
            tls,
            transport,
        }),
    })
}

pub fn transport_from_query(
    q: &std::collections::HashMap<String, String>,
) -> Result<Transport, WispError> {
    let mut t = Transport::default();
    let ty = q.get("type").map(String::as_str).unwrap_or("tcp");
    match ty {
        "ws" => {
            t.network = Network::Ws;
            t.path = q.get("path").cloned().filter(|s| !s.is_empty());
            t.host = q.get("host").cloned().filter(|s| !s.is_empty());
        }
        "grpc" => {
            t.network = Network::Grpc;
            t.service_name = q.get("serviceName").cloned().filter(|s| !s.is_empty());
        }
        "httpupgrade" => {
            t.network = Network::HttpUpgrade;
            t.path = q.get("path").cloned().filter(|s| !s.is_empty());
            t.host = q.get("host").cloned().filter(|s| !s.is_empty());
        }
        "http" | "h2" => {
            t.network = Network::Http;
            t.path = q.get("path").cloned().filter(|s| !s.is_empty());
            t.host = q.get("host").cloned().filter(|s| !s.is_empty());
        }
        "" | "tcp" | "raw" => {
            t.network = Network::Tcp;
            if q.get("headerType").map(String::as_str) == Some("http") {
                t.header_type_http = true;
                t.path = q.get("path").cloned().filter(|s| !s.is_empty());
                t.host = q.get("host").cloned().filter(|s| !s.is_empty());
            }
        }
        _ => return Err(WispError::UnsupportedTransport),
    }
    Ok(t)
}
