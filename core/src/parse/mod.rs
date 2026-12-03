mod common;
mod hysteria2;
mod proxy;
mod shadowsocks;
mod trojan;
mod tuic;
mod vless;
mod vmess;
mod wireguard;

pub(crate) use common::b64_decode_string as common_b64_decode_string;

use crate::error::WispError;
use crate::model::Config;

/// Parse a single share-link URI into a Config.
pub fn parse_uri(uri: &str) -> Result<Config, WispError> {
    if uri.len() > crate::limits::MAX_PROFILE_URI_BYTES {
        return Err(WispError::InputTooLarge);
    }
    let trimmed = uri.trim();
    let scheme = trimmed
        .split("://")
        .next()
        .unwrap_or("")
        .to_ascii_lowercase();
    match scheme.as_str() {
        "vless" => vless::parse(trimmed),
        "vmess" => vmess::parse(trimmed),
        "trojan" => trojan::parse(trimmed),
        "ss" => shadowsocks::parse(trimmed),
        "hysteria2" | "hy2" => hysteria2::parse(trimmed),
        "tuic" => tuic::parse(trimmed),
        "socks" | "socks4" | "socks4a" | "socks5" | "socks5h" => proxy::parse_socks(trimmed),
        "http" | "https" => proxy::parse_http(trimmed),
        "wireguard" | "wg" => wireguard::parse(trimmed),
        "anytls" => proxy::parse_anytls(trimmed),
        "naive+https" | "naive+quic" => proxy::parse_naive(trimmed),
        _ => Err(WispError::UnsupportedScheme(scheme)),
    }
}
