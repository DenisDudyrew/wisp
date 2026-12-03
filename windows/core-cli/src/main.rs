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
    let command = std::env::args().nth(1).ok_or("Expected parse, parse-report, or smart-config")?;
    let mut input = String::new();
    io::stdin().read_to_string(&mut input).map_err(|e| e.to_string())?;

    match command.as_str() {
        "parse" | "parse-report" => {
            let trimmed = input.trim();
            let (parsed, skipped) = if trimmed.contains("://") && !trimmed.contains('\n') {
                (vec![wisp_core::parse_config(trimmed).map_err(|e| e.to_string())?], Default::default())
            } else if command == "parse-report" {
                let report = wisp_core::parse_subscription_report(&input).map_err(|e| e.to_string())?;
                (report.configs, report.skipped)
            } else {
                (wisp_core::parse_subscription_content(trimmed).map_err(|e| e.to_string())?, Default::default())
            };
            let nodes: Vec<Node> = parsed.into_iter().map(|p| Node {
                id: p.id,
                name: p.name,
                protocol: p.protocol,
                server: p.server,
                port: p.port,
                raw_uri: p.raw_uri,
            }).collect();
            let result = if command == "parse-report" {
                serde_json::json!({ "nodes": nodes, "skipped": skipped })
            } else {
                serde_json::to_value(nodes).map_err(|e| e.to_string())?
            };
            println!("{result}");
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
        _ => return Err("Expected parse, parse-report, or smart-config".into()),
    }
    Ok(())
}
