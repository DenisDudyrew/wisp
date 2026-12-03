use crate::model::Config;
use crate::parse::parse_uri;
use crate::{SkippedProfiles, WispError};

/// Parse subscription content: either a plain newline-separated list of URIs,
/// or a base64 blob of such a list (the de-facto standard for v2ray subs).
pub fn parse_subscription(content: &str) -> Result<Vec<Config>, WispError> {
    let (configs, skipped) = parse_subscription_with_report(content)?;
    if configs.is_empty() {
        if skipped.unsupported_transport > 0
            && skipped.unsupported_scheme == 0
            && skipped.invalid == 0
        {
            return Err(WispError::UnsupportedTransport);
        }
        return Err(WispError::EmptySubscription);
    }
    Ok(configs)
}

pub(crate) fn parse_subscription_with_report(
    content: &str,
) -> Result<(Vec<Config>, SkippedProfiles), WispError> {
    if content.len() > crate::limits::MAX_SUBSCRIPTION_BYTES {
        return Err(WispError::InputTooLarge);
    }
    let trimmed = content.trim();
    if trimmed.is_empty() {
        return Err(WispError::EmptySubscription);
    }

    let text = if looks_like_uri_list(trimmed) {
        content.to_string()
    } else {
        match crate::parse::common_b64_decode_string(trimmed) {
            Ok(decoded) => decoded,
            Err(_) => content.to_string(), // maybe plain text with garbage; try as-is
        }
    };
    if text.len() > crate::limits::MAX_SUBSCRIPTION_BYTES {
        return Err(WispError::InputTooLarge);
    }

    let mut configs = Vec::new();
    let mut skipped = SkippedProfiles::default();
    for (index, line) in text.lines().enumerate() {
        let line = line.trim();
        if line.is_empty() || !line.contains("://") {
            continue;
        }
        match parse_uri(line) {
            Ok(cfg) => {
                if configs.len() == crate::limits::MAX_SUBSCRIPTION_PROFILES {
                    return Err(WispError::TooManyProfiles);
                }
                configs.push(cfg);
            }
            Err(error) => {
                let (count, sample) = match error {
                    WispError::UnsupportedTransport => (
                        &mut skipped.unsupported_transport,
                        &mut skipped.unsupported_transport_lines,
                    ),
                    WispError::UnsupportedScheme(_) => (
                        &mut skipped.unsupported_scheme,
                        &mut skipped.unsupported_scheme_lines,
                    ),
                    _ => (&mut skipped.invalid, &mut skipped.invalid_lines),
                };
                *count += 1;
                if sample.len() < 3 {
                    sample.push((index + 1) as u32);
                }
            }
        }
    }

    if configs.is_empty()
        && skipped.unsupported_transport == 0
        && skipped.unsupported_scheme == 0
        && skipped.invalid == 0
    {
        return Err(WispError::EmptySubscription);
    }
    Ok((configs, skipped))
}

fn looks_like_uri_list(text: &str) -> bool {
    text.lines()
        .next()
        .map(|l| l.contains("://"))
        .unwrap_or(false)
}
