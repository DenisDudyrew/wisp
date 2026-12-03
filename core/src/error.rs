use thiserror::Error;

#[derive(Debug, Error, uniffi::Error)]
pub enum WispError {
    #[error("unsupported or missing scheme: {0}")]
    UnsupportedScheme(String),
    #[error("unsupported proxy transport")]
    UnsupportedTransport,
    #[error("invalid config URI: {0}")]
    InvalidUri(String),
    #[error("bad base64 payload: {0}")]
    BadBase64(String),
    #[error("bad JSON payload: {0}")]
    BadJson(String),
    #[error("no usable configs found in subscription content")]
    EmptySubscription,
    #[error("input exceeds the supported size limit")]
    InputTooLarge,
    #[error("subscription contains more than the supported number of profiles")]
    TooManyProfiles,
    #[error("domain rules exceed the supported count")]
    TooManyRouteDomains,
}
