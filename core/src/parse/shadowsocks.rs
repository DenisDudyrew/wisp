use super::common::*;
use crate::error::WispError;
use crate::model::*;

/// SIP002 share links:
///   ss://base64(method:password)@host:port?plugin=...#name
///   ss://method:password@host:port#name            (plain userinfo)
///   ss://base64(method:password@host:port)#name    (legacy, whole payload encoded)
///
/// Parsed manually (no url crate): standard-base64 userinfo can contain `/`
/// and `=` which are not valid raw URL characters.
pub fn parse(uri: &str) -> Result<Config, WispError> {
    let body = uri
        .strip_prefix("ss://")
        .ok_or_else(|| WispError::InvalidUri("missing ss:// prefix".into()))?;

    let (body, name) = match body.split_once('#') {
        Some((b, f)) => (b, pct_decode(f)),
        None => (body, String::new()),
    };
    let (body, plugin_raw) = match body.split_once('?') {
        Some((b, q)) => (b, Some(q)),
        None => (body, None),
    };

    let (plugin, plugin_opts) = plugin_raw
        .and_then(|q| {
            q.split('&').find_map(|pair| pair.strip_prefix("plugin="))
        })
        .map(|raw| {
            let decoded = pct_decode(raw);
            match decoded.split_once(';') {
                Some((name, opts)) => (Some(name.to_string()), Some(opts.to_string())),
                None => (Some(decoded), None),
            }
        })
        .unwrap_or((None, None));

    let (method, password, server, port) = if let Some((userinfo, addr)) = body.rsplit_once('@') {
        // SIP002 form: userinfo @ host:port
        let decoded = if userinfo.contains(':') {
            pct_decode(userinfo)
        } else {
            b64_decode_string(userinfo)?
        };
        let (method, password) = decoded
            .split_once(':')
            .ok_or_else(|| WispError::InvalidUri("ss: expected method:password".into()))?;
        let (host, port) = split_host_port(addr)?;
        (method.to_string(), password.to_string(), host, port)
    } else {
        // Legacy form: whole method:password@host:port is base64 encoded
        let decoded = b64_decode_string(body.trim_end_matches('/'))?;
        let (creds, addr) = decoded
            .rsplit_once('@')
            .ok_or_else(|| WispError::InvalidUri("ss legacy: missing @".into()))?;
        let (method, password) = creds
            .split_once(':')
            .ok_or_else(|| WispError::InvalidUri("ss legacy: expected method:password".into()))?;
        let (host, port) = split_host_port(addr)?;
        (method.to_string(), password.to_string(), host, port)
    };

    if method.is_empty() || password.is_empty() {
        return Err(WispError::InvalidUri("ss: empty method or password".into()));
    }

    Ok(Config {
        name,
        server,
        port,
        raw_uri: uri.to_string(),
        kind: ConfigKind::Shadowsocks(ShadowsocksConfig {
            method,
            password,
            plugin,
            plugin_opts,
        }),
    })
}

fn split_host_port(addr: &str) -> Result<(String, u16), WispError> {
    let (host, port_str) = addr
        .rsplit_once(':')
        .ok_or_else(|| WispError::InvalidUri("ss: missing port".into()))?;
    let port: u16 = port_str
        .trim_end_matches('/')
        .parse()
        .map_err(|_| WispError::InvalidUri(format!("ss: bad port {port_str}")))?;
    let host = host.trim_matches(|c| c == '[' || c == ']').to_string();
    if host.is_empty() {
        return Err(WispError::InvalidUri("ss: missing host".into()));
    }
    Ok((host, port))
}
