use crate::error::WispError;
use base64::engine::general_purpose::{STANDARD, STANDARD_NO_PAD, URL_SAFE, URL_SAFE_NO_PAD};
use base64::Engine;
use percent_encoding::percent_decode_str;
use std::collections::HashMap;
use url::Url;

/// Try several base64 flavours (standard / url-safe, padded / raw).
pub fn b64_decode_any(input: &str) -> Result<Vec<u8>, WispError> {
    let trimmed = input.trim();
    for eng in [&URL_SAFE_NO_PAD, &URL_SAFE, &STANDARD_NO_PAD, &STANDARD] {
        if let Ok(bytes) = eng.decode(trimmed) {
            return Ok(bytes);
        }
    }
    Err(WispError::BadBase64(input.chars().take(64).collect()))
}

pub fn b64_decode_string(input: &str) -> Result<String, WispError> {
    let bytes = b64_decode_any(input)?;
    String::from_utf8(bytes).map_err(|e| WispError::BadBase64(e.to_string()))
}

pub fn pct_decode(input: &str) -> String {
    percent_decode_str(input)
        .decode_utf8()
        .map(|s| s.into_owned())
        .unwrap_or_else(|_| input.to_string())
}

/// Parse `scheme://...` into a Url. The scheme is normalised to `http` so the
/// url crate applies full host/port/IPv6 parsing (opaque-host rules of
/// non-special schemes break on some real-world links).
pub fn parse_url(uri: &str, scheme: &str) -> Result<(Url, Option<u16>), WispError> {
    let rest = uri
        .strip_prefix(&format!("{scheme}://"))
        .ok_or_else(|| WispError::InvalidUri(format!("missing {scheme}:// prefix")))?;
    let normalised = format!("http://{rest}");
    let url = Url::parse(&normalised).map_err(|e| WispError::InvalidUri(e.to_string()))?;
    // HTTP elides an explicit :80. HTTPS preserves it while applying the
    // same authority and IPv6 parsing rules. An omitted port stays absent.
    let port = url.port().or_else(|| {
        Url::parse(&format!("https://{rest}"))
            .ok()
            .and_then(|url| url.port())
    });
    Ok((url, port))
}

/// Query parameters of a share link as a decoded map (first value wins).
pub fn query_map(url: &Url) -> HashMap<String, String> {
    let mut map = HashMap::new();
    for (k, v) in url.query_pairs() {
        map.entry(k.into_owned()).or_insert_with(|| v.into_owned());
    }
    map
}

pub fn url_host(url: &Url) -> Result<String, WispError> {
    url.host_str()
        .map(|h| h.trim_matches(|c| c == '[' || c == ']').to_string())
        .ok_or_else(|| WispError::InvalidUri("missing host".into()))
}

pub fn url_port(explicit_port: Option<u16>, default: Option<u16>) -> Result<u16, WispError> {
    match explicit_port.or(default) {
        Some(p) => Ok(p),
        None => Err(WispError::InvalidUri("missing port".into())),
    }
}

pub fn fragment_name(url: &Url) -> String {
    url.fragment().map(pct_decode).unwrap_or_default()
}
