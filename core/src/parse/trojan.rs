use super::common::*;
use super::vless::transport_from_query;
use crate::error::WispError;
use crate::model::*;

/// trojan://password@host:port?sni=&security=&type=...#name
pub fn parse(uri: &str) -> Result<Config, WispError> {
    let (url, explicit_port) = parse_url(uri, "trojan")?;
    let q = query_map(&url);

    let password = pct_decode(url.username());
    if password.is_empty() {
        return Err(WispError::InvalidUri("trojan: missing password".into()));
    }

    let mut tls = TlsParams {
        enabled: true, // trojan is TLS by definition
        server_name: q
            .get("sni")
            .or_else(|| q.get("peer"))
            .cloned()
            .filter(|s| !s.is_empty()),
        insecure: q.get("allowInsecure").map(|v| v == "1").unwrap_or(false),
        alpn: q
            .get("alpn")
            .map(|s| {
                s.split(',')
                    .filter(|v| !v.is_empty())
                    .map(str::to_owned)
                    .collect()
            })
            .unwrap_or_default(),
        utls_fingerprint: q.get("fp").cloned().filter(|v| !v.is_empty()),
        ..Default::default()
    };
    if q.get("security").map(String::as_str) == Some("none") {
        tls.enabled = false;
    }

    Ok(Config {
        name: fragment_name(&url),
        server: url_host(&url)?,
        port: url_port(explicit_port, Some(443))?,
        raw_uri: uri.to_string(),
        kind: ConfigKind::Trojan(TrojanConfig {
            password,
            tls,
            transport: transport_from_query(&q)?,
        }),
    })
}
