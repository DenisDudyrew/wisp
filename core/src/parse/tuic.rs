use super::common::*;
use crate::error::WispError;
use crate::model::*;

/// tuic://uuid:password@host:port?sni=&congestion_control=&alpn=#name
pub fn parse(uri: &str) -> Result<Config, WispError> {
    let url = parse_url(uri, "tuic")?;
    let q = query_map(&url);

    let uuid = pct_decode(url.username());
    let password = url.password().map(pct_decode).unwrap_or_default();
    if uuid.is_empty() {
        return Err(WispError::InvalidUri("tuic: missing uuid".into()));
    }

    let tls = TlsParams {
        enabled: true,
        server_name: q.get("sni").cloned().filter(|s| !s.is_empty()),
        insecure: q
            .get("allow_insecure")
            .or_else(|| q.get("allowInsecure"))
            .map(|v| v == "1")
            .unwrap_or(false),
        alpn: q
            .get("alpn")
            .map(|v| v.split(',').map(|s| s.trim().to_string()).collect())
            .unwrap_or_default(),
        ..Default::default()
    };

    Ok(Config {
        name: fragment_name(&url),
        server: url_host(&url)?,
        port: url_port(&url, Some(443))?,
        raw_uri: uri.to_string(),
        kind: ConfigKind::Tuic(TuicConfig {
            uuid,
            password,
            congestion_control: q
                .get("congestion_control")
                .cloned()
                .filter(|s| !s.is_empty()),
            udp_relay_mode: q
                .get("udp_relay_mode")
                .cloned()
                .filter(|s| !s.is_empty()),
            tls,
        }),
    })
}
