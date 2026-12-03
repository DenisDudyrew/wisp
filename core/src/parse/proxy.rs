use super::common::*;
use crate::error::WispError;
use crate::model::*;
use std::collections::HashMap;

fn tls_from_query(q: &HashMap<String, String>, enabled: bool) -> TlsParams {
    TlsParams {
        enabled,
        server_name: q.get("sni").cloned().filter(|s| !s.is_empty()),
        insecure: q
            .get("insecure")
            .or_else(|| q.get("allowInsecure"))
            .or_else(|| q.get("allow_insecure"))
            .map(|v| v == "1" || v.eq_ignore_ascii_case("true"))
            .unwrap_or(false),
        alpn: q
            .get("alpn")
            .map(|v| {
                v.split(',')
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(str::to_string)
                    .collect()
            })
            .unwrap_or_default(),
        utls_fingerprint: q.get("fp").cloned().filter(|s| !s.is_empty()),
        ..Default::default()
    }
}

/// socks://, socks4://, socks4a://, socks5:// and socks5h:// share links.
pub fn parse_socks(uri: &str) -> Result<Config, WispError> {
    let scheme = uri.split("://").next().unwrap_or("").to_ascii_lowercase();
    let version = match scheme.as_str() {
        "socks4" => "4",
        "socks4a" => "4a",
        _ => "5",
    };
    let normalised = uri.replacen(&format!("{scheme}://"), "socks://", 1);
    let (url, explicit_port) = parse_url(&normalised, "socks")?;
    let mut username = pct_decode(url.username());
    let mut password = url.password().map(pct_decode);

    // v2rayN also accepts base64(username:password) in the userinfo.
    if password.is_none() && !username.is_empty() {
        if let Ok(decoded) = b64_decode_string(&username) {
            if let Some((user, pass)) = decoded.split_once(':') {
                username = user.to_string();
                password = Some(pass.to_string());
            }
        }
    }

    Ok(Config {
        name: fragment_name(&url),
        server: url_host(&url)?,
        port: url_port(explicit_port, Some(1080))?,
        raw_uri: uri.to_string(),
        kind: ConfigKind::Socks(SocksConfig {
            version: version.to_string(),
            username: (!username.is_empty()).then_some(username),
            password: password.filter(|s| !s.is_empty()),
        }),
    })
}

/// http:// and https:// proxy share links, with optional Basic auth.
pub fn parse_http(uri: &str) -> Result<Config, WispError> {
    let secure = uri
        .split("://")
        .next()
        .map(|s| s.eq_ignore_ascii_case("https"))
        .unwrap_or(false);
    let scheme = if secure { "https" } else { "http" };
    let (url, explicit_port) = parse_url(uri, scheme)?;
    let q = query_map(&url);
    let username = pct_decode(url.username());
    let password = url.password().map(pct_decode).filter(|s| !s.is_empty());

    Ok(Config {
        name: fragment_name(&url),
        server: url_host(&url)?,
        port: url_port(explicit_port, Some(if secure { 443 } else { 80 }))?,
        raw_uri: uri.to_string(),
        kind: ConfigKind::Http(HttpConfig {
            username: (!username.is_empty()).then_some(username),
            password,
            tls: tls_from_query(&q, secure),
        }),
    })
}

/// anytls://password@host:port?sni=&insecure=#name
pub fn parse_anytls(uri: &str) -> Result<Config, WispError> {
    let (url, explicit_port) = parse_url(uri, "anytls")?;
    let q = query_map(&url);
    let password = pct_decode(url.username());
    if password.is_empty() {
        return Err(WispError::InvalidUri("anytls: missing password".into()));
    }
    Ok(Config {
        name: fragment_name(&url),
        server: url_host(&url)?,
        port: url_port(explicit_port, Some(443))?,
        raw_uri: uri.to_string(),
        kind: ConfigKind::AnyTls(AnyTlsConfig {
            password,
            tls: tls_from_query(&q, true),
        }),
    })
}

/// naive+https:// and naive+quic:// proxy links.
pub fn parse_naive(uri: &str) -> Result<Config, WispError> {
    let scheme = uri.split("://").next().unwrap_or("").to_ascii_lowercase();
    let quic = scheme == "naive+quic";
    let normalised = uri.replacen(&format!("{scheme}://"), "https://", 1);
    let (url, explicit_port) = parse_url(&normalised, "https")?;
    let q = query_map(&url);
    let username = pct_decode(url.username());
    let password = url.password().map(pct_decode).unwrap_or_default();
    if username.is_empty() || password.is_empty() {
        return Err(WispError::InvalidUri(
            "naive: missing username or password".into(),
        ));
    }
    Ok(Config {
        name: fragment_name(&url),
        server: url_host(&url)?,
        port: url_port(explicit_port, Some(443))?,
        raw_uri: uri.to_string(),
        kind: ConfigKind::Naive(NaiveConfig {
            username,
            password,
            quic,
            tls: tls_from_query(&q, true),
        }),
    })
}
