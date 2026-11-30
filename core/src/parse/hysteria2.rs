use super::common::*;
use crate::error::WispError;
use crate::model::*;

/// hysteria2://password@host:port?sni=&insecure=&obfs=&obfs-password=#name
/// (hy2:// accepted as an alias)
pub fn parse(uri: &str) -> Result<Config, WispError> {
    let normalised = uri.replacen("hy2://", "hysteria2://", 1);
    let url = parse_url(&normalised, "hysteria2")?;
    let q = query_map(&url);

    // some clients stuff "password:extra" or just the password in userinfo
    let password = pct_decode(url.username());
    if password.is_empty() {
        return Err(WispError::InvalidUri("hysteria2: missing password".into()));
    }

    let tls = TlsParams {
        enabled: true, // hysteria2 is always TLS
        server_name: q.get("sni").cloned().filter(|s| !s.is_empty()),
        insecure: q.get("insecure").map(|v| v == "1").unwrap_or(false),
        ..Default::default()
    };

    Ok(Config {
        name: fragment_name(&url),
        server: url_host(&url)?,
        port: url_port(&url, Some(443))?,
        raw_uri: uri.to_string(),
        kind: ConfigKind::Hysteria2(Hysteria2Config {
            password,
            obfs: q.get("obfs").cloned().filter(|s| !s.is_empty()),
            obfs_password: q
                .get("obfs-password")
                .cloned()
                .filter(|s| !s.is_empty()),
            tls,
            up_mbps: q.get("upmbps").and_then(|v| v.parse().ok()),
            down_mbps: q.get("downmbps").and_then(|v| v.parse().ok()),
        }),
    })
}
