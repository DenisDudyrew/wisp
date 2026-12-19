mod error;
mod limits;
mod model;
mod parse;
mod routing;
mod singbox;
mod subscription;
mod structured;
mod xray;
pub use routing::*;

pub use error::WispError;
pub use model::Config;
pub use parse::parse_uri;
pub use subscription::{merge_subscription_formats, parse_subscription};

uniffi::setup_scaffolding!();

/// Flat, Swift-friendly view of a parsed config.
#[derive(Debug, Clone, uniffi::Record)]
pub struct ConfigInfo {
    pub id: String,
    pub name: String,
    pub protocol: String,
    pub server: String,
    pub port: u16,
    pub raw_uri: String,
    /// sing-box outbound JSON for this config.
    pub singbox_outbound: String,
}

fn to_info(cfg: &Config) -> Result<ConfigInfo, WispError> {
    let outbound = serde_json::to_string(&singbox::outbound_json(cfg))
        .map_err(|e| WispError::InvalidUri(e.to_string()))?;
    Ok(ConfigInfo {
        id: cfg.id(),
        name: cfg.display_name(),
        protocol: cfg.protocol().label().to_string(),
        server: cfg.server.clone(),
        port: cfg.port,
        raw_uri: cfg.raw_uri.clone(),
        singbox_outbound: outbound,
    })
}

/// Parse v2rayN/sing-box share links, including VLESS, VMess, Trojan,
/// Shadowsocks, Hysteria2, TUIC, SOCKS, HTTP(S), WireGuard, AnyTLS and Naive.
#[uniffi::export]
pub fn parse_config(input: &str) -> Result<ConfigInfo, WispError> {
    let cfg = parse_uri(input)?;
    to_info(&cfg)
}

/// Parse subscription content (plain list or base64 blob) into configs.
#[uniffi::export]
pub fn parse_subscription_content(content: &str) -> Result<Vec<ConfigInfo>, WispError> {
    let cfgs = parse_subscription(content)?;
    cfgs.iter().map(to_info).collect()
}

#[derive(Debug, Default, uniffi::Record, serde::Serialize)]
pub struct SkippedProfiles {
    pub unsupported_transport: u32,
    pub unsupported_transport_lines: Vec<u32>,
    pub unsupported_scheme: u32,
    pub unsupported_scheme_lines: Vec<u32>,
    pub invalid: u32,
    pub invalid_lines: Vec<u32>,
}

#[derive(Debug, uniffi::Record)]
pub struct SubscriptionImport {
    pub configs: Vec<ConfigInfo>,
    pub skipped: SkippedProfiles,
}

/// Parse a subscription and report rejected profiles without returning their URIs.
#[uniffi::export]
pub fn parse_subscription_report(content: &str) -> Result<SubscriptionImport, WispError> {
    let (configs, skipped) = subscription::parse_subscription_with_report(content)?;
    Ok(SubscriptionImport {
        configs: configs.iter().map(to_info).collect::<Result<_, _>>()?,
        skipped,
    })
}

/// Minimal full sing-box config (tun in, this config out) as JSON.
/// The packet-tunnel extension feeds this string to libbox.
#[uniffi::export]
pub fn singbox_full_config(raw_uri: &str, tun_name: &str) -> Result<String, WispError> {
    let cfg = parse_uri(raw_uri)?;
    serde_json::to_string(&singbox::full_config_json(&cfg, tun_name))
        .map_err(|e| WispError::InvalidUri(e.to_string()))
}

/// A full tunnel config that probes all supplied nodes and switches between
/// them automatically. `ranked` delegates selection to the local Clash API
/// client. Other modes are `auto`, `speed`, `stability`, and `manual`.
#[uniffi::export]
pub fn singbox_smart_config(
    raw_uris: Vec<String>,
    selected_raw_uri: String,
    mode: String,
    direct_domains: Vec<String>,
    proxy_domains: Vec<String>,
    tun_name: String,
) -> Result<String, WispError> {
    routed_config(
        raw_uris,
        selected_raw_uri,
        mode,
        RoutingPolicy {
            mode: "custom".into(),
            allow_lan: false,
            direct_domains,
            proxy_domains,
            region: String::new(),
        },
        tun_name,
    )
}

#[uniffi::export]
pub fn routed_config(
    raw_uris: Vec<String>,
    selected_raw_uri: String,
    mode: String,
    policy: RoutingPolicy,
    tun_name: String,
) -> Result<String, WispError> {
    let direct_domains = &policy.direct_domains;
    let proxy_domains = &policy.proxy_domains;
    if raw_uris.is_empty() {
        return Err(WispError::InvalidUri("no proxy profiles".into()));
    }
    if raw_uris.len() > limits::MAX_SUBSCRIPTION_PROFILES {
        return Err(WispError::TooManyProfiles);
    }
    let payload_bytes = raw_uris
        .iter()
        .map(|raw| raw.len())
        .chain(direct_domains.iter().map(|domain| domain.len()))
        .chain(proxy_domains.iter().map(|domain| domain.len()))
        .fold(0usize, |total, length| total.saturating_add(length));
    if payload_bytes > limits::MAX_SUBSCRIPTION_BYTES {
        return Err(WispError::InputTooLarge);
    }
    if direct_domains.len() > limits::MAX_ROUTE_DOMAINS
        || proxy_domains.len() > limits::MAX_ROUTE_DOMAINS
    {
        return Err(WispError::TooManyRouteDomains);
    }
    let mut seen = std::collections::HashSet::new();
    let mut configs = Vec::new();
    let selected = selected_raw_uri.trim();
    for raw in &raw_uris {
        match parse_uri(raw) {
            Ok(config) if seen.insert(raw.trim()) => configs.push(config),
            Ok(_) => {}
            // Older versions could save these profiles after silently converting them to TCP.
            Err(WispError::UnsupportedTransport) if mode != "manual" || raw.trim() != selected => {}
            Err(error) => return Err(error),
        }
    }
    if configs.is_empty() {
        return Err(WispError::UnsupportedTransport);
    }
    let mut root = singbox::smart_config_json(&configs, Some(selected), &mode, &tun_name);
    policy.plan()?.apply(&mut root);
    serde_json::to_string(&root).map_err(|e| WispError::InvalidUri(e.to_string()))
}

fn normalize_route_domains(domains: Vec<String>) -> Result<Vec<String>, WispError> {
    domains
        .into_iter()
        .map(|domain| {
            domain
                .trim()
                .trim_start_matches('.')
                .trim_end_matches('.')
                .to_ascii_lowercase()
        })
        .filter(|domain| !domain.is_empty())
        .map(|domain| {
            let domain = if domain.is_ascii() {
                domain
            } else {
                match url::Host::parse(&domain) {
                    Ok(url::Host::Domain(d)) => d,
                    _ => return Err(WispError::InvalidUri("invalid domain route".into())),
                }
            };
            let valid = domain.len() <= 253
                && domain.split('.').all(|label| {
                    !label.is_empty()
                        && label.len() <= 63
                        && label.as_bytes()[0].is_ascii_alphanumeric()
                        && label.as_bytes()[label.len() - 1].is_ascii_alphanumeric()
                        && label
                            .bytes()
                            .all(|b| b.is_ascii_alphanumeric() || b == b'-')
                });
            if valid {
                Ok(domain)
            } else {
                Err(WispError::InvalidUri("invalid domain route".into()))
            }
        })
        .collect()
}

#[uniffi::export]
pub fn core_version() -> String {
    env!("CARGO_PKG_VERSION").to_string()
}
