use super::common::*;
use crate::error::WispError;
use crate::model::*;

fn required_key(value: Option<&String>, field: &str) -> Result<String, WispError> {
    let key = value
        .cloned()
        .filter(|s| !s.is_empty())
        .ok_or_else(|| WispError::InvalidUri(format!("wireguard: missing {field}")))?;
    if !matches!(b64_decode_any(&key), Ok(bytes) if bytes.len() == 32) {
        return Err(WispError::InvalidUri(format!("wireguard: invalid {field}")));
    }
    Ok(key)
}

/// v2rayN WireGuard URI:
/// wireguard://private-key@host:port?publickey=...&address=...&mtu=...#name
pub fn parse(uri: &str) -> Result<Config, WispError> {
    let normalised = uri.replacen("wg://", "wireguard://", 1);
    let (url, explicit_port) = parse_url(&normalised, "wireguard")?;
    let q = query_map(&url);
    let private_key = required_key(Some(&pct_decode(url.username())), "private key")?;
    let public_key = required_key(
        q.get("publickey")
            .or_else(|| q.get("public_key"))
            .or_else(|| q.get("peerPublicKey")),
        "public key",
    )?;
    let pre_shared_key = q
        .get("presharedkey")
        .or_else(|| q.get("pre_shared_key"))
        .or_else(|| q.get("psk"))
        .filter(|s| !s.is_empty())
        .map(|value| required_key(Some(value), "pre-shared key"))
        .transpose()?;
    let local_address = q
        .get("address")
        .map(|value| {
            value
                .split(',')
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(str::to_string)
                .collect::<Vec<_>>()
        })
        .unwrap_or_default();
    if local_address.is_empty() {
        return Err(WispError::InvalidUri(
            "wireguard: missing local address".into(),
        ));
    }
    let allowed_ips = q
        .get("allowedips")
        .or_else(|| q.get("allowed_ips"))
        .map(|value| {
            value
                .split(',')
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(str::to_string)
                .collect::<Vec<_>>()
        })
        .filter(|values| !values.is_empty())
        .unwrap_or_else(|| vec!["0.0.0.0/0".into(), "::/0".into()]);
    let reserved = q
        .get("reserved")
        .map(|value| {
            value
                .split(',')
                .filter(|s| !s.trim().is_empty())
                .map(|s| {
                    s.trim().parse::<u8>().map_err(|_| {
                        WispError::InvalidUri("wireguard: invalid reserved bytes".into())
                    })
                })
                .collect::<Result<Vec<_>, _>>()
        })
        .transpose()?
        .unwrap_or_default();
    let mtu = q
        .get("mtu")
        .map(|value| {
            value
                .parse::<u32>()
                .ok()
                .filter(|mtu| *mtu > 0)
                .ok_or_else(|| WispError::InvalidUri("wireguard: invalid mtu".into()))
        })
        .transpose()?;
    let persistent_keepalive = q
        .get("keepalive")
        .or_else(|| q.get("persistentkeepalive"))
        .map(|value| {
            value.parse::<u16>().map_err(|_| {
                WispError::InvalidUri("wireguard: invalid persistent keepalive".into())
            })
        })
        .transpose()?;

    Ok(Config {
        name: fragment_name(&url),
        server: url_host(&url)?,
        port: url_port(explicit_port, Some(51820))?,
        raw_uri: uri.to_string(),
        kind: ConfigKind::WireGuard(WireGuardConfig {
            private_key,
            public_key,
            pre_shared_key,
            local_address,
            allowed_ips,
            mtu,
            persistent_keepalive,
            reserved,
        }),
    })
}
