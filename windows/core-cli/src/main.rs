use serde::{Deserialize, Serialize};
use std::io::{self, Read};

#[derive(Serialize)]
struct Node {
    id: String,
    name: String,
    protocol: String,
    server: String,
    port: u16,
    raw_uri: String,
}

#[derive(Deserialize)]
struct SmartRequest {
    raw_uris: Vec<String>,
    selected_raw_uri: String,
    mode: String,
}

fn main() {
    if let Err(message) = run() {
        eprintln!("{message}");
        std::process::exit(1);
    }
}

fn run() -> Result<(), String> {
    let command = std::env::args().nth(1).ok_or("Expected parse or smart-config")?;
    let mut input = String::new();
    io::stdin().read_to_string(&mut input).map_err(|e| e.to_string())?;

    match command.as_str() {
        "parse" => {
            let trimmed = input.trim();
            let parsed = if trimmed.contains("://") && !trimmed.contains('\n') {
                vec![wisp_core::parse_config(trimmed).map_err(|e| e.to_string())?]
            } else {
                wisp_core::parse_subscription_content(trimmed).map_err(|e| e.to_string())?
            };
            let nodes: Vec<Node> = parsed.into_iter().map(|p| Node {
                id: p.id,
                name: p.name,
                protocol: p.protocol,
                server: p.server,
                port: p.port,
                raw_uri: p.raw_uri,
            }).collect();
            println!("{}", serde_json::to_string(&nodes).map_err(|e| e.to_string())?);
        }
        "smart-config" => {
            let request: SmartRequest = serde_json::from_str(&input).map_err(|e| e.to_string())?;
            let config = wisp_core::singbox_smart_config(
                request.raw_uris,
                request.selected_raw_uri,
                request.mode,
                Vec::new(),
                Vec::new(),
                "wisp".to_string(),
            ).map_err(|e| e.to_string())?;
            println!("{config}");
        }
        _ => return Err("Expected parse or smart-config".into()),
    }
    Ok(())
}
