use crate::model::*;
use serde_json::{json, Map, Value};

/// Render a parsed Config as a sing-box outbound JSON object.
pub fn outbound_json(cfg: &Config) -> Value {
    if let ConfigKind::WireGuard(c) = &cfg.kind {
        return wireguard_endpoint_json(cfg, c);
    }
    let mut out = Map::new();
    out.insert("tag".into(), Value::String(cfg.id()));
    out.insert("server".into(), json!(cfg.server));
    out.insert("server_port".into(), json!(cfg.port));

    match &cfg.kind {
        ConfigKind::Vless(c) => {
            out.insert("type".into(), json!("vless"));
            out.insert("uuid".into(), json!(c.uuid));
            if let Some(flow) = &c.flow {
                out.insert("flow".into(), json!(flow));
            }
            insert_tls(&mut out, &c.tls);
            insert_transport(&mut out, &c.transport);
        }
        ConfigKind::Vmess(c) => {
            out.insert("type".into(), json!("vmess"));
            out.insert("uuid".into(), json!(c.uuid));
            out.insert("security".into(), json!(c.security));
            insert_tls(&mut out, &c.tls);
            insert_transport(&mut out, &c.transport);
        }
        ConfigKind::Trojan(c) => {
            out.insert("type".into(), json!("trojan"));
            out.insert("password".into(), json!(c.password));
            insert_tls(&mut out, &c.tls);
            insert_transport(&mut out, &c.transport);
        }
        ConfigKind::Shadowsocks(c) => {
            out.insert("type".into(), json!("shadowsocks"));
            out.insert("method".into(), json!(c.method));
            out.insert("password".into(), json!(c.password));
            if let Some(plugin) = &c.plugin {
                out.insert("plugin".into(), json!(plugin));
                if let Some(opts) = &c.plugin_opts {
                    out.insert("plugin_opts".into(), json!(opts));
                }
            }
        }
        ConfigKind::Hysteria2(c) => {
            out.insert("type".into(), json!("hysteria2"));
            out.insert("password".into(), json!(c.password));
            if let (Some(obfs), Some(pass)) = (&c.obfs, &c.obfs_password) {
                out.insert("obfs".into(), json!({ "type": obfs, "password": pass }));
            }
            if let Some(up) = c.up_mbps {
                out.insert("up_mbps".into(), json!(up));
            }
            if let Some(down) = c.down_mbps {
                out.insert("down_mbps".into(), json!(down));
            }
            insert_tls(&mut out, &c.tls);
        }
        ConfigKind::Tuic(c) => {
            out.insert("type".into(), json!("tuic"));
            out.insert("uuid".into(), json!(c.uuid));
            out.insert("password".into(), json!(c.password));
            if let Some(cc) = &c.congestion_control {
                out.insert("congestion_control".into(), json!(cc));
            }
            if let Some(mode) = &c.udp_relay_mode {
                out.insert("udp_relay_mode".into(), json!(mode));
            }
            insert_tls(&mut out, &c.tls);
        }
        ConfigKind::Socks(c) => {
            out.insert("type".into(), json!("socks"));
            out.insert("version".into(), json!(c.version));
            if let Some(username) = &c.username {
                out.insert("username".into(), json!(username));
            }
            if let Some(password) = &c.password {
                out.insert("password".into(), json!(password));
            }
        }
        ConfigKind::Http(c) => {
            out.insert("type".into(), json!("http"));
            if let Some(username) = &c.username {
                out.insert("username".into(), json!(username));
            }
            if let Some(password) = &c.password {
                out.insert("password".into(), json!(password));
            }
            insert_tls(&mut out, &c.tls);
        }
        ConfigKind::AnyTls(c) => {
            out.insert("type".into(), json!("anytls"));
            out.insert("password".into(), json!(c.password));
            insert_tls(&mut out, &c.tls);
        }
        ConfigKind::Naive(c) => {
            out.insert("type".into(), json!("naive"));
            out.insert("username".into(), json!(c.username));
            out.insert("password".into(), json!(c.password));
            if c.quic {
                out.insert("quic".into(), json!(true));
            }
            insert_tls(&mut out, &c.tls);
        }
        ConfigKind::WireGuard(_) => unreachable!("handled above"),
    }
    Value::Object(out)
}

/// sing-box 1.14 exposes WireGuard as an endpoint rather than an outbound.
pub fn endpoint_json(cfg: &Config) -> Option<Value> {
    let ConfigKind::WireGuard(c) = &cfg.kind else {
        return None;
    };
    Some(wireguard_endpoint_json(cfg, c))
}

fn wireguard_endpoint_json(cfg: &Config, c: &WireGuardConfig) -> Value {
    let mut peer = Map::new();
    peer.insert("address".into(), json!(cfg.server));
    peer.insert("port".into(), json!(cfg.port));
    peer.insert("public_key".into(), json!(c.public_key));
    peer.insert("allowed_ips".into(), json!(c.allowed_ips));
    if let Some(key) = &c.pre_shared_key {
        peer.insert("pre_shared_key".into(), json!(key));
    }
    if let Some(keepalive) = c.persistent_keepalive {
        peer.insert("persistent_keepalive_interval".into(), json!(keepalive));
    }
    if !c.reserved.is_empty() {
        peer.insert("reserved".into(), json!(c.reserved));
    }
    let mut out = Map::new();
    out.insert("type".into(), json!("wireguard"));
    out.insert("tag".into(), json!(cfg.id()));
    out.insert("system".into(), json!(false));
    out.insert("address".into(), json!(c.local_address));
    out.insert("private_key".into(), json!(c.private_key));
    if let Some(mtu) = c.mtu {
        out.insert("mtu".into(), json!(mtu));
    }
    out.insert("peers".into(), json!([Value::Object(peer)]));
    Value::Object(out)
}

fn insert_tls(out: &mut Map<String, Value>, tls: &TlsParams) {
    if !tls.enabled {
        return;
    }
    let mut t = Map::new();
    t.insert("enabled".into(), json!(true));
    if let Some(sni) = &tls.server_name {
        t.insert("server_name".into(), json!(sni));
    }
    if tls.insecure {
        t.insert("insecure".into(), json!(true));
    }
    if !tls.alpn.is_empty() {
        t.insert("alpn".into(), json!(tls.alpn));
    }
    if let Some(fp) = &tls.utls_fingerprint {
        t.insert("utls".into(), json!({ "enabled": true, "fingerprint": fp }));
    }
    if let Some(reality) = &tls.reality {
        let mut r = Map::new();
        r.insert("enabled".into(), json!(true));
        r.insert("public_key".into(), json!(reality.public_key));
        if let Some(sid) = &reality.short_id {
            r.insert("short_id".into(), json!(sid));
        }
        t.insert("reality".into(), Value::Object(r));
    }
    out.insert("tls".into(), Value::Object(t));
}

fn insert_transport(out: &mut Map<String, Value>, tr: &Transport) {
    let v = match tr.network {
        Network::Tcp => {
            if tr.header_type_http {
                let mut h = Map::new();
                h.insert("type".into(), json!("http"));
                if let Some(host) = &tr.host {
                    h.insert("host".into(), json!([host]));
                }
                if let Some(path) = &tr.path {
                    h.insert("path".into(), json!(path));
                }
                Value::Object(h)
            } else {
                return;
            }
        }
        Network::Ws => {
            let mut w = Map::new();
            w.insert("type".into(), json!("ws"));
            if let Some(path) = &tr.path {
                w.insert("path".into(), json!(path));
            }
            if let Some(host) = &tr.host {
                w.insert("headers".into(), json!({ "Host": host }));
            }
            Value::Object(w)
        }
        Network::Grpc => {
            let mut g = Map::new();
            g.insert("type".into(), json!("grpc"));
            if let Some(sn) = &tr.service_name {
                g.insert("service_name".into(), json!(sn));
            }
            Value::Object(g)
        }
        Network::Http => {
            let mut h = Map::new();
            h.insert("type".into(), json!("http"));
            if let Some(host) = &tr.host {
                h.insert("host".into(), json!([host]));
            }
            if let Some(path) = &tr.path {
                h.insert("path".into(), json!(path));
            }
            Value::Object(h)
        }
        Network::HttpUpgrade => {
            let mut h = Map::new();
            h.insert("type".into(), json!("httpupgrade"));
            if let Some(host) = &tr.host {
                h.insert("host".into(), json!(host));
            }
            if let Some(path) = &tr.path {
                h.insert("path".into(), json!(path));
            }
            Value::Object(h)
        }
        Network::Quic => return, // native protocols handle quic themselves
    };
    out.insert("transport".into(), v);
}

/// Full minimal sing-box config: tun inbound + the given outbound + direct/block.
/// Used by the macOS privileged helper to run sing-box CLI with one chosen config.
pub fn full_config_json(cfg: &Config, tun_name: &str) -> Value {
    smart_config_json(
        std::slice::from_ref(cfg),
        Some(&cfg.raw_uri),
        "manual",
        &[],
        &[],
        tun_name,
    )
}

/// Build one tunnel with sing-box's URL-test group over every imported node.
/// sing-box probes through each complete proxy and handles group failover.
pub fn smart_config_json(
    configs: &[Config],
    selected_raw_uri: Option<&str>,
    mode: &str,
    direct_domains: &[String],
    proxy_domains: &[String],
    tun_name: &str,
) -> Value {
    // WireGuard endpoints cannot join sing-box URL-test groups. They remain
    // available in manual mode; automatic groups contain only real outbounds.
    let proxy_configs: Vec<&Config> = configs
        .iter()
        .filter(|cfg| !matches!(cfg.kind, ConfigKind::WireGuard(_)))
        .collect();
    let proxy_outbounds: Vec<Value> = proxy_configs.iter().map(|cfg| outbound_json(cfg)).collect();
    let proxy_tags: Vec<String> = proxy_configs.iter().map(|cfg| cfg.id()).collect();
    let endpoints: Vec<Value> = configs.iter().filter_map(endpoint_json).collect();
    let chosen = configs
        .iter()
        .find(|cfg| Some(cfg.raw_uri.as_str()) == selected_raw_uri)
        .map(Config::id)
        .unwrap_or_else(|| configs[0].id());
    let ranked = mode == "ranked" && configs.len() > 1;
    let automatic = mode != "ranked" && mode != "manual" && proxy_tags.len() > 1;
    let final_tag = if ranked {
        "wisp-ranked"
    } else if automatic {
        "wisp-auto"
    } else {
        &chosen
    };
    let mut outbounds = proxy_outbounds;
    if ranked {
        outbounds.push(json!({
            "type": "selector",
            "tag": "wisp-ranked",
            "outbounds": configs.iter().map(Config::id).collect::<Vec<_>>(),
            "default": chosen,
            "interrupt_exist_connections": true
        }));
    } else if automatic {
        outbounds.push(json!({
            "type": "urltest",
            "tag": "wisp-auto",
            "outbounds": proxy_tags,
            "url": "https://www.gstatic.com/generate_204",
            "interval": if mode == "stability" { "60s" } else { "30s" },
            "tolerance": if mode == "speed" { 1 } else if mode == "stability" { 200 } else { 50 },
            "interrupt_exist_connections": true
        }));
    }
    outbounds.extend([
        json!({ "type": "direct", "tag": "direct" }),
        json!({ "type": "block", "tag": "block" }),
    ]);
    let mut rules = vec![
        json!({ "action": "sniff" }),
        json!({ "protocol": "dns", "action": "hijack-dns" }),
    ];
    let direct_domains: Vec<&str> = direct_domains
        .iter()
        .map(|d| d.trim().trim_start_matches('.'))
        .filter(|d| !d.is_empty())
        .collect();
    let proxy_domains: Vec<&str> = proxy_domains
        .iter()
        .map(|d| d.trim().trim_start_matches('.'))
        .filter(|d| !d.is_empty())
        .collect();
    if !proxy_domains.is_empty() {
        rules.push(
            json!({ "domain_suffix": proxy_domains, "action": "route", "outbound": final_tag }),
        );
    }
    if !direct_domains.is_empty() {
        rules.push(
            json!({ "domain_suffix": direct_domains, "action": "route", "outbound": "direct" }),
        );
    }

    let mut root = json!({
        // Avoid recording destination metadata and connection activity in root logs.
        "log": { "level": "warn", "timestamp": true },
        "dns": {
            "servers": [
                { "type": "https", "tag": "remote", "server": "8.8.8.8", "detour": final_tag },
                { "type": "local", "tag": "local" }
            ],
            "final": "remote",
            "strategy": "ipv4_only"
        },
        "inbounds": [
            {
                "type": "tun",
                "tag": "tun-in",
                "interface_name": tun_name,
                "address": [ "172.19.0.1/30", "fdfe:dcba:9876::1/126" ],
                "mtu": 9000,
                "auto_route": true,
                "strict_route": true,
                "stack": "system"
            }
        ],
        "outbounds": outbounds,
        "experimental": {
            "clash_api": { "external_controller": "127.0.0.1:19090" }
        },
        "route": {
            "final": final_tag,
            "auto_detect_interface": true,
            // Resolve the proxy server's own hostname outside the tunnel so
            // the outbound can bootstrap without a DNS/proxy dependency loop.
            "default_domain_resolver": { "server": "local", "strategy": "ipv4_only" },
            "rules": rules
        }
    });
    // On macOS the system resolver points back into this tunnel. Bootstrap
    // proxy hostnames independently, without a recursive system lookup.
    if tun_name.starts_with("utun") {
        root["dns"]["servers"][1] = json!({
            "type": "https", "tag": "bootstrap", "server": "1.1.1.1"
        });
        root["route"]["default_domain_resolver"]["server"] = json!("bootstrap");
    }
    if !endpoints.is_empty() {
        root["endpoints"] = Value::Array(endpoints);
    }
    root
}
