use thiserror::Error;

#[derive(Debug, Error, uniffi::Error)]
pub enum WispError {
    #[error("unsupported or missing scheme: {0}")]
    UnsupportedScheme(String),
    #[error("invalid config URI: {0}")]
    InvalidUri(String),
    #[error("bad base64 payload: {0}")]
    BadBase64(String),
    #[error("bad JSON payload: {0}")]
    BadJson(String),
    #[error("no usable configs found in subscription content")]
    EmptySubscription,
}
