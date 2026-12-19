use super::common::*;
use crate::error::WispError;
use crate::model::*;
use serde::Deserialize;

#[derive(Debug, Deserialize)]
struct VmessShare {
    #[serde(default)]
    ps: String,
    add: Option<String>,
    #[serde(default)]
    port: serde_json::Value,
    id: Option<String>,
    #[serde(default)]
    aid: serde_json::Value,
    #[serde(default)]
    scy: Option<String>,
    #[serde(default)]
    net: Option<String>,
    #[serde(default, rename = "type")]
    ty: Option<String>,
    #[serde(default)]
    host: Option<String>,
    #[serde(default)]
    path: Option<String>,
    #[serde(default)]
    tls: Option<String>,
    #[serde(default)]
    sni: Option<String>,
    #[serde(default)]
    alpn: Option<String>,
    #[serde(default)]
    fp: Option<String>,
}

fn value_as_u32(v: &serde_json::Value) -> u32 {
    match v {
        serde_json::Value::Number(n) => n.as_u64().unwrap_or(0) as u32,
        serde_json::Value::String(s) => s.parse().unwrap_or(0),
        _ => 0,
    }
}

fn value_as_u16(v: &serde_json::Value) -> Option<u16> {
    let n = value_as_u32(v);
    if n == 0 || n > u16::MAX as u32 {
        None
    } else {
        Some(n as u16)
    }
}

/// vmess://base64(json)
pub fn parse(uri: &str) -> Result<Config, WispError> {
    let payload = uri
        .strip_prefix("vmess://")
        .ok_or_else(|| WispError::InvalidUri("missing vmess:// prefix".into()))?;
    let json_text = b64_decode_string(payload)
        .or_else(|_| b64_decode_string(payload.trim_end_matches(['#', '/'])))?;
    let share: VmessShare =
        serde_json::from_str(&json_text).map_err(|e| WispError::BadJson(e.to_string()))?;

    let server = share
        .add
        .filter(|s| !s.is_empty())
        .ok_or_else(|| WispError::InvalidUri("vmess: missing add".into()))?;
    let port = value_as_u16(&share.port)
        .ok_or_else(|| WispError::InvalidUri("vmess: missing port".into()))?;
    let uuid = share
        .id
        .filter(|s| !s.is_empty())
        .ok_or_else(|| WispError::InvalidUri("vmess: missing id".into()))?;

    let mut tls = TlsParams::default();
    if share.tls.as_deref() == Some("tls") {
        tls.enabled = true;
        tls.server_name = share.sni.clone().filter(|s| !s.is_empty());
        tls.utls_fingerprint = share.fp.clone().filter(|s| !s.is_empty());
        tls.alpn = share
            .alpn
            .as_deref()
            .map(|v| v.split(',').map(|s| s.trim().to_string()).collect())
            .unwrap_or_default();
    }

    let mut transport = Transport::default();
    match share.net.as_deref().unwrap_or("tcp") {
        "ws" => {
            transport.network = Network::Ws;
            transport.path = share.path.clone().filter(|s| !s.is_empty());
            transport.host = share.host.clone().filter(|s| !s.is_empty());
        }
        "grpc" => {
            transport.network = Network::Grpc;
            transport.service_name = share.path.clone().filter(|s| !s.is_empty());
        }
        "httpupgrade" => {
            transport.network = Network::HttpUpgrade;
            transport.path = share.path.clone().filter(|s| !s.is_empty());
            transport.host = share.host.clone().filter(|s| !s.is_empty());
        }
        "http" | "h2" => {
            transport.network = Network::Http;
            transport.path = share.path.clone().filter(|s| !s.is_empty());
            transport.host = share.host.clone().filter(|s| !s.is_empty());
        }
        "" | "tcp" | "raw" => {
            transport.network = Network::Tcp;
            if share.ty.as_deref() == Some("http") {
                transport.header_type_http = true;
                transport.path = share.path.clone().filter(|s| !s.is_empty());
                transport.host = share.host.clone().filter(|s| !s.is_empty());
            }
        }
        _ => return Err(WispError::UnsupportedTransport),
    }

    Ok(Config {
        name: share.ps,
        server,
        port,
        raw_uri: uri.to_string(),
        kind: ConfigKind::Vmess(VmessConfig {
            uuid,
            security: share
                .scy
                .filter(|s| !s.is_empty())
                .unwrap_or_else(|| "auto".into()),
            alter_id: value_as_u32(&share.aid),
            tls,
            transport,
        }),
    })
}
