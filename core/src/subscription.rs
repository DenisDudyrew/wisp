use crate::error::WispError;
use crate::model::Config;
use crate::parse::parse_uri;

/// Parse subscription content: either a plain newline-separated list of URIs,
/// or a base64 blob of such a list (the de-facto standard for v2ray subs).
pub fn parse_subscription(content: &str) -> Result<Vec<Config>, WispError> {
    if content.len() > crate::limits::MAX_SUBSCRIPTION_BYTES {
        return Err(WispError::InputTooLarge);
    }
    let trimmed = content.trim();
    if trimmed.is_empty() {
        return Err(WispError::EmptySubscription);
    }

    let text = if looks_like_uri_list(trimmed) {
        trimmed.to_string()
    } else {
        match crate::parse::common_b64_decode_string(trimmed) {
            Ok(decoded) => decoded,
            Err(_) => trimmed.to_string(), // maybe plain text with garbage; try as-is
        }
    };
    if text.len() > crate::limits::MAX_SUBSCRIPTION_BYTES {
        return Err(WispError::InputTooLarge);
    }

    let mut configs = Vec::new();
    for line in text.lines() {
        let line = line.trim();
        if line.is_empty() || !line.contains("://") {
            continue;
        }
        if let Ok(cfg) = parse_uri(line) {
            if configs.len() == crate::limits::MAX_SUBSCRIPTION_PROFILES {
                return Err(WispError::TooManyProfiles);
            }
            configs.push(cfg);
        }
    }

    if configs.is_empty() {
        return Err(WispError::EmptySubscription);
    }
    Ok(configs)
}

fn looks_like_uri_list(text: &str) -> bool {
    text.lines()
        .next()
        .map(|l| l.contains("://"))
        .unwrap_or(false)
}
