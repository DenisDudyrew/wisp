use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Protocol {
    Vless,
    Vmess,
    Trojan,
    Shadowsocks,
    Hysteria2,
    Tuic,
    Socks,
    Http,
    WireGuard,
    AnyTls,
    Naive,
}

impl Protocol {
    pub fn label(self) -> &'static str {
        match self {
            Protocol::Vless => "VLESS",
            Protocol::Vmess => "VMess",
            Protocol::Trojan => "Trojan",
            Protocol::Shadowsocks => "Shadowsocks",
            Protocol::Hysteria2 => "Hysteria2",
            Protocol::Tuic => "TUIC",
            Protocol::Socks => "SOCKS",
            Protocol::Http => "HTTP",
            Protocol::WireGuard => "WireGuard",
            Protocol::AnyTls => "AnyTLS",
            Protocol::Naive => "Naive",
        }
    }
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct RealityParams {
    pub public_key: String,
    pub short_id: Option<String>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct TlsParams {
    pub enabled: bool,
    pub server_name: Option<String>,
    pub insecure: bool,
    pub alpn: Vec<String>,
    pub utls_fingerprint: Option<String>,
    pub reality: Option<RealityParams>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Network {
    Tcp,
    Ws,
    Grpc,
    Http,
    HttpUpgrade,
    Quic,
}

impl Default for Network {
    fn default() -> Self {
        Network::Tcp
    }
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct Transport {
    pub network: Network,
    pub path: Option<String>,
    pub host: Option<String>,
    pub service_name: Option<String>,
    /// VMess/VLESS legacy: header type "http" over raw tcp
    pub header_type_http: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct VlessConfig {
    pub uuid: String,
    pub flow: Option<String>,
    pub encryption: Option<String>,
    pub tls: TlsParams,
    pub transport: Transport,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct VmessConfig {
    pub uuid: String,
    pub security: String,
    pub alter_id: u32,
    pub tls: TlsParams,
    pub transport: Transport,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct TrojanConfig {
    pub password: String,
    pub tls: TlsParams,
    pub transport: Transport,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ShadowsocksConfig {
    pub method: String,
    pub password: String,
    pub plugin: Option<String>,
    pub plugin_opts: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Hysteria2Config {
    pub password: String,
    pub obfs: Option<String>,
    pub obfs_password: Option<String>,
    pub tls: TlsParams,
    pub up_mbps: Option<u32>,
    pub down_mbps: Option<u32>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct TuicConfig {
    pub uuid: String,
    pub password: String,
    pub congestion_control: Option<String>,
    pub udp_relay_mode: Option<String>,
    pub tls: TlsParams,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SocksConfig {
    pub version: String,
    pub username: Option<String>,
    pub password: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct HttpConfig {
    pub username: Option<String>,
    pub password: Option<String>,
    pub tls: TlsParams,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct WireGuardConfig {
    pub private_key: String,
    pub public_key: String,
    pub pre_shared_key: Option<String>,
    pub local_address: Vec<String>,
    pub allowed_ips: Vec<String>,
    pub mtu: Option<u32>,
    pub persistent_keepalive: Option<u16>,
    pub reserved: Vec<u8>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct AnyTlsConfig {
    pub password: String,
    pub tls: TlsParams,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct NaiveConfig {
    pub username: String,
    pub password: String,
    pub quic: bool,
    pub tls: TlsParams,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(tag = "protocol", rename_all = "lowercase")]
pub enum ConfigKind {
    Vless(VlessConfig),
    Vmess(VmessConfig),
    Trojan(TrojanConfig),
    Shadowsocks(ShadowsocksConfig),
    Hysteria2(Hysteria2Config),
    Tuic(TuicConfig),
    Socks(SocksConfig),
    Http(HttpConfig),
    WireGuard(WireGuardConfig),
    AnyTls(AnyTlsConfig),
    Naive(NaiveConfig),
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Config {
    pub name: String,
    pub server: String,
    pub port: u16,
    pub raw_uri: String,
    pub kind: ConfigKind,
}

impl Config {
    pub fn protocol(&self) -> Protocol {
        match &self.kind {
            ConfigKind::Vless(_) => Protocol::Vless,
            ConfigKind::Vmess(_) => Protocol::Vmess,
            ConfigKind::Trojan(_) => Protocol::Trojan,
            ConfigKind::Shadowsocks(_) => Protocol::Shadowsocks,
            ConfigKind::Hysteria2(_) => Protocol::Hysteria2,
            ConfigKind::Tuic(_) => Protocol::Tuic,
            ConfigKind::Socks(_) => Protocol::Socks,
            ConfigKind::Http(_) => Protocol::Http,
            ConfigKind::WireGuard(_) => Protocol::WireGuard,
            ConfigKind::AnyTls(_) => Protocol::AnyTls,
            ConfigKind::Naive(_) => Protocol::Naive,
        }
    }

    pub fn tls(&self) -> Option<&TlsParams> {
        match &self.kind {
            ConfigKind::Vless(c) => Some(&c.tls),
            ConfigKind::Vmess(c) => Some(&c.tls),
            ConfigKind::Trojan(c) => Some(&c.tls),
            ConfigKind::Hysteria2(c) => Some(&c.tls),
            ConfigKind::Tuic(c) => Some(&c.tls),
            ConfigKind::Http(c) => Some(&c.tls),
            ConfigKind::AnyTls(c) => Some(&c.tls),
            ConfigKind::Naive(c) => Some(&c.tls),
            ConfigKind::Shadowsocks(_) | ConfigKind::Socks(_) | ConfigKind::WireGuard(_) => None,
        }
    }

    pub fn transport(&self) -> Option<&Transport> {
        match &self.kind {
            ConfigKind::Vless(c) => Some(&c.transport),
            ConfigKind::Vmess(c) => Some(&c.transport),
            ConfigKind::Trojan(c) => Some(&c.transport),
            _ => None,
        }
    }

    /// Stable short id derived from the raw URI (FNV-1a).
    pub fn id(&self) -> String {
        fnv1a_hex(self.raw_uri.as_bytes())
    }

    pub fn display_name(&self) -> String {
        if self.name.is_empty() {
            format!("{}:{}", self.server, self.port)
        } else {
            self.name.clone()
        }
    }
}

pub fn fnv1a_hex(bytes: &[u8]) -> String {
    let mut hash: u64 = 0xcbf29ce484222325;
    for &b in bytes {
        hash ^= b as u64;
        hash = hash.wrapping_mul(0x100000001b3);
    }
    format!("{hash:016x}")
}
