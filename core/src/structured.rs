// Convert data only, never load remote providers or run a supplied configuration.
use crate::{limits::*, parse_uri, Config, SkippedProfiles, WispError};
use base64::{engine::general_purpose::STANDARD, Engine};
use percent_encoding::{utf8_percent_encode, NON_ALPHANUMERIC};
use serde_json::{json, Value};
use std::collections::HashSet;

type Report = Result<(Vec<Config>, SkippedProfiles), WispError>;

pub(crate) fn parse(text: &str) -> Option<Report> {
    let text = text.trim_start_matches('\u{feff}').trim_start();
    if text.starts_with(['[', '{']) {
        if let Ok(root) = serde_json::from_str::<Value>(text) {
            return Some(extract(&root));
        }
    }
    if text.lines().any(|l| l.trim_start().starts_with("proxies:")) || text.starts_with("{proxies:")
    {
        return Some(parse_clash(text));
    }
    None
}

fn parse_clash(text: &str) -> Report {
    // Deserialize only inline proxies. Provider URLs, rules and groups are inert.
    #[derive(serde::Deserialize)]
    struct Clash {
        proxies: Vec<serde_yaml_ng::Value>,
    }
    let mut feed: Clash = serde_yaml_ng::from_str(text).map_err(|_| invalid())?;
    if feed.proxies.len() > MAX_SUBSCRIPTION_PROFILES * 4 {
        return Err(WispError::TooManyProfiles);
    }
    for node in &mut feed.proxies {
        node.apply_merge().map_err(|_| invalid())?;
    }
    let nodes = serde_json::to_value(feed.proxies).map_err(|_| invalid())?;
    extract(&nodes)
}

fn list(v: &Value) -> &[Value] {
    v.as_array().map(Vec::as_slice).unwrap_or_default()
}
fn extract(root: &Value) -> Report {
    let mut configs = Vec::new();
    let mut skipped = SkippedProfiles::default();
    let mut seen = HashSet::new();
    let mut bytes = 0;
    let mut attempts = 0;
    let items = root
        .as_array()
        .map(Vec::as_slice)
        .unwrap_or(std::slice::from_ref(root));
    // Aggregated Xray profiles often precede the per-location profiles.
    // Prefer the latter's remarks over internal routing tags when deduplicating.
    let mut groups: Vec<_> = items.iter().collect();
    groups.sort_by_key(|item| {
        list(&item["outbounds"])
            .iter()
            .filter(|o| {
                matches!(
                    pick(o, &["/protocol"]),
                    "vless"
                        | "vmess"
                        | "trojan"
                        | "shadowsocks"
                        | "hysteria"
                        | "http"
                        | "socks"
                        | "wireguard"
                )
            })
            .take(2)
            .count()
            > 1
    });
    for item in groups {
        let entries = list(&item["proxies"])
            .iter()
            .chain(list(&item["outbounds"]))
            .chain(list(&item["endpoints"]));
        let single = if item.get("type").is_some() || item.get("protocol").is_some() {
            Some(item)
        } else {
            None
        };
        for (index, out) in entries.chain(single).enumerate() {
            let kind = pick(out, &["/protocol", "/type"]);
            if matches!(
                kind,
                "direct"
                    | "block"
                    | "dns"
                    | "selector"
                    | "urltest"
                    | "freedom"
                    | "blackhole"
                    | "reject"
                    | "loopback"
            ) {
                continue;
            }
            let name = if index > 0 && out.get("tag").is_some() {
                pick(out, &["/tag"])
            } else {
                pick(item, &["/remarks"])
            };
            let name = if name.is_empty() {
                pick(out, &["/name", "/tag"])
            } else {
                name
            };
            // Xray lists servers and credentials separately. Iterate references so a
            // large server list cannot multiply the size of the original document.
            let settings = &out["settings"];
            let servers = if matches!(kind, "vless" | "vmess") {
                &settings["vnext"]
            } else {
                &settings["servers"]
            };
            for server in one_or_many(servers, settings) {
                for user in one_or_many(&server["users"], server) {
                    attempts += 1;
                    if attempts > MAX_SUBSCRIPTION_PROFILES * 4 {
                        return Err(WispError::TooManyProfiles);
                    }
                    let result =
                        convert(kind, out, name, server, user).and_then(|uri| parse_uri(&uri));
                    match result {
                        Ok(cfg) => {
                            let mut key = crate::singbox::outbound_json(&cfg);
                            key.as_object_mut().unwrap().remove("tag");
                            if !seen.insert(key) {
                                continue;
                            }
                            bytes += cfg.raw_uri.len();
                            if bytes > MAX_SUBSCRIPTION_BYTES {
                                return Err(WispError::InputTooLarge);
                            }
                            if configs.len() >= MAX_SUBSCRIPTION_PROFILES {
                                return Err(WispError::TooManyProfiles);
                            }
                            configs.push(cfg);
                        }
                        Err(WispError::UnsupportedTransport) => skipped.unsupported_transport += 1,
                        Err(WispError::UnsupportedScheme(_)) => skipped.unsupported_scheme += 1,
                        Err(_) => skipped.invalid += 1,
                    }
                }
            }
        }
    }
    if configs.is_empty() {
        return Err(WispError::EmptySubscription);
    }
    Ok((configs, skipped))
}

fn pick<'a>(o: &'a Value, paths: &[&str]) -> &'a str {
    paths
        .iter()
        .filter_map(|p| o.pointer(p)?.as_str())
        .find(|s| !s.is_empty())
        .unwrap_or("")
}
fn scalar(v: &Value) -> String {
    match v {
        Value::String(s) => s.clone(),
        Value::Number(n) => n.to_string(),
        Value::Array(a) => a.iter().map(scalar).collect::<Vec<_>>().join(","),
        _ => String::new(),
    }
}
fn field(o: &Value, paths: &[&str]) -> String {
    paths
        .iter()
        .filter_map(|p| o.pointer(p))
        .map(scalar)
        .find(|s| !s.is_empty())
        .unwrap_or_default()
}
fn esc(s: &str) -> String {
    utf8_percent_encode(s, NON_ALPHANUMERIC).to_string()
}
fn invalid() -> WispError {
    WispError::InvalidUri("invalid structured profile".into())
}
fn required(s: &str) -> Result<&str, WispError> {
    if s.is_empty() {
        Err(invalid())
    } else {
        Ok(s)
    }
}
fn authority(host: &str, port: &str) -> Result<String, WispError> {
    let port = port
        .parse::<u16>()
        .ok()
        .filter(|n| *n != 0)
        .ok_or_else(invalid)?;
    let host = host
        .strip_prefix('[')
        .and_then(|s| s.strip_suffix(']'))
        .unwrap_or(host);
    if let Ok(ip) = host.parse::<std::net::Ipv6Addr>() {
        return Ok(format!("[{ip}]:{port}"));
    }
    if host.is_empty()
        || !host
            .bytes()
            .all(|c| c.is_ascii_alphanumeric() || b".-_".contains(&c))
    {
        return Err(invalid());
    }
    Ok(format!("{host}:{port}"))
}

fn one_or_many<'a>(items: &'a Value, fallback: &'a Value) -> &'a [Value] {
    if list(items).is_empty() {
        std::slice::from_ref(fallback)
    } else {
        list(items)
    }
}

fn convert(
    kind: &str,
    o: &Value,
    name: &str,
    server: &Value,
    account: &Value,
) -> Result<String, WispError> {
    let get = |paths: &[&str]| pick(o, paths);
    let val = |paths: &[&str]| field(o, paths);
    let yes = |paths: &[&str]| {
        paths
            .iter()
            .any(|p| o.pointer(p) == Some(&Value::Bool(true)))
    };
    if [
        "/detour",
        "/dialer-proxy",
        "/proxySettings",
        "/streamSettings/sockopt/dialerProxy",
        "/tls/certificate",
        "/tls/certificate_path",
        "/tls/client_certificate",
        "/tls/client_certificate_path",
        "/tls/certificate_public_key_sha256",
        "/streamSettings/tlsSettings/certificates",
        "/streamSettings/tlsSettings/pinnedPeerCertSha256",
        "/streamSettings/tlsSettings/pinnedPeerCertPublicKeySha256",
        "/streamSettings/tlsSettings/pinnedPeerCertificateChainSha256",
        "/streamSettings/tlsSettings/pinnedPeerCertificatePublicKeySha256",
        "/streamSettings/tlsSettings/echConfigList",
        "/tls/ech/config",
        "/tls/ech/config_path",
    ]
    .iter()
    .any(|p| o.pointer(p).is_some_and(|v| !v.is_null()))
        || yes(&["/tls/ech/enabled", "/ech-opts/enable"])
    {
        return Err(WispError::UnsupportedTransport);
    }
    if kind == "hysteria" && o.get("protocol").is_some() {
        return crate::xray::link(o, name).ok_or_else(invalid);
    }
    let mut scheme = match kind {
        "shadowsocks" => "ss",
        "hy2" => "hysteria2",
        "socks5" | "socks4" | "socks4a" => "socks",
        "vless" | "vmess" | "trojan" | "ss" | "anytls" | "naive" | "http" | "https" | "socks"
        | "tuic" | "hysteria2" | "wireguard" => kind,
        _ => return Err(WispError::UnsupportedScheme(String::new())),
    };
    let wg = scheme == "wireguard";
    if list(&o["peers"]).len() > 1 || list(&o["settings"]["peers"]).len() > 1 {
        return Err(WispError::UnsupportedTransport);
    }
    let host = if server["address"].is_string() {
        pick(server, &["/address"])
    } else {
        get(&["/server", "/peers/0/address"])
    };
    let port = if server.get("port").is_some() {
        scalar(&server["port"])
    } else {
        val(&["/server_port", "/port", "/peers/0/port"])
    };
    let addr = if wg && host.is_empty() {
        let (h, p) = required(get(&["/settings/peers/0/endpoint"]))?
            .rsplit_once(':')
            .ok_or_else(invalid)?;
        authority(h, p)?
    } else {
        authority(host, &port)?
    };
    let uuid = account["id"].as_str().unwrap_or_else(|| get(&["/uuid"]));
    let pass = if account.get("pass").is_some() {
        scalar(&account["pass"])
    } else if server.get("password").is_some() {
        scalar(&server["password"])
    } else {
        val(&["/password"])
    };
    let user = account["user"]
        .as_str()
        .unwrap_or_else(|| get(&["/username"]));
    let security = get(&["/streamSettings/security"]);
    let reality =
        security == "reality" || yes(&["/tls/reality/enabled"]) || o.get("reality-opts").is_some();
    if reality && scheme != "vless" || !matches!(security, "" | "none" | "tls" | "reality") {
        return Err(WispError::UnsupportedTransport);
    }
    let tls = reality || security == "tls" || yes(&["/tls", "/tls/enabled"]) || kind == "https";
    if matches!(scheme, "hysteria2" | "tuic" | "anytls" | "naive")
        && o.pointer("/tls/enabled") == Some(&Value::Bool(false))
    {
        return Err(WispError::UnsupportedTransport);
    }

    let sni = get(&[
        "/sni",
        "/servername",
        "/tls/server_name",
        "/streamSettings/tlsSettings/serverName",
        "/streamSettings/realitySettings/serverName",
    ]);
    let alpn = val(&["/alpn", "/tls/alpn", "/streamSettings/tlsSettings/alpn"]);
    let fp = get(&[
        "/client-fingerprint",
        "/tls/utls/fingerprint",
        "/streamSettings/tlsSettings/fingerprint",
        "/streamSettings/realitySettings/fingerprint",
    ]);
    let mut q = url::form_urlencoded::Serializer::new(String::new());
    let mut add = |k: &str, v: &str| {
        if !v.is_empty() {
            q.append_pair(k, v);
        }
    };
    add("sni", sni);
    add("alpn", &alpn);
    add("fp", fp);
    if matches!(scheme, "vless" | "vmess" | "trojan") {
        let net = get(&["/transport/type", "/streamSettings/network", "/network"]);
        let net = match net {
            "" | "raw" | "tcp" => "tcp",
            "ws" | "http" | "h2" | "grpc" | "httpupgrade" => net,
            _ => return Err(WispError::UnsupportedTransport),
        };
        let path = get(&[
            "/transport/path",
            "/ws-opts/path",
            "/http-opts/path/0",
            "/h2-opts/path",
            "/streamSettings/wsSettings/path",
            "/streamSettings/httpupgradeSettings/path",
            "/streamSettings/httpSettings/path",
        ]);
        let header = get(&[
            "/transport/headers/Host",
            "/transport/headers/host",
            "/transport/host/0",
            "/transport/host",
            "/ws-opts/headers/Host",
            "/ws-opts/headers/host",
            "/h2-opts/host/0",
            "/http-opts/headers/Host/0",
            "/streamSettings/wsSettings/headers/Host",
            "/streamSettings/wsSettings/host",
            "/streamSettings/httpupgradeSettings/host",
            "/streamSettings/httpSettings/host/0",
        ]);
        let service = get(&[
            "/transport/service_name",
            "/grpc-opts/grpc-service-name",
            "/streamSettings/grpcSettings/serviceName",
        ]);
        let sec = if reality {
            "reality"
        } else if tls {
            "tls"
        } else {
            "none"
        };
        if scheme == "vmess" {
            let cipher = account["security"]
                .as_str()
                .unwrap_or_else(|| get(&["/cipher", "/security"]));
            let aid = if account.get("alterId").is_some() {
                scalar(&account["alterId"])
            } else {
                val(&["/alterId", "/alter_id"])
            };
            let share = json!({
                "ps":name, "add":host, "port":port, "id":required(uuid)?,
                "scy":cipher, "aid":aid, "net":net, "tls":sec, "sni":sni,
                "fp":fp, "alpn":alpn, "host":header,
                "path":if net=="grpc"{service}else{path}
            });
            return Ok(format!("vmess://{}", STANDARD.encode(share.to_string())));
        }
        add(
            "security",
            if scheme == "trojan"
                && security.is_empty()
                && o.pointer("/tls/enabled") != Some(&Value::Bool(false))
            {
                "tls"
            } else {
                sec
            },
        );
        add("type", net);
        add("path", path);
        add("host", header);
        add("serviceName", service);
        if reality {
            add(
                "pbk",
                required(get(&[
                    "/tls/reality/public_key",
                    "/reality-opts/public-key",
                    "/streamSettings/realitySettings/publicKey",
                    "/streamSettings/realitySettings/password",
                ]))?,
            );
            add(
                "sid",
                get(&[
                    "/tls/reality/short_id",
                    "/reality-opts/short-id",
                    "/streamSettings/realitySettings/shortId",
                ]),
            );
        }
    }
    let auth = match scheme {
        "vless" => {
            if !matches!(
                account["encryption"]
                    .as_str()
                    .unwrap_or_else(|| get(&["/encryption"])),
                "" | "none"
            ) {
                return Err(WispError::UnsupportedTransport);
            }
            add(
                "flow",
                account["flow"].as_str().unwrap_or_else(|| get(&["/flow"])),
            );
            esc(required(uuid)?)
        }
        "ss" => {
            let method = required(
                account["method"]
                    .as_str()
                    .unwrap_or_else(|| get(&["/method", "/cipher"])),
            )?;
            if let Some(plugin) = o["plugin"].as_str().filter(|s| !s.is_empty()) {
                if o.get("plugin-opts").is_some() {
                    return Err(WispError::UnsupportedTransport);
                }
                let opts = get(&["/plugin_opts"]);
                add("plugin", &format!("{plugin};{opts}"));
            }
            STANDARD.encode(format!("{method}:{}", required(&pass)?))
        }
        "hysteria2" => {
            match get(&["/obfs/type", "/obfs"]) {
                mask @ ("salamander" | "gecko") => {
                    add("obfs", mask);
                    add(
                        "obfs-password",
                        required(get(&["/obfs/password", "/obfs-password"]))?,
                    );
                }
                "" => (),
                _ => return Err(WispError::UnsupportedTransport),
            }
            add("upmbps", &val(&["/up_mbps", "/up"]));
            add("downmbps", &val(&["/down_mbps", "/down"]));
            esc(required(&pass)?)
        }
        "tuic" => {
            add(
                "congestion_control",
                get(&["/congestion_control", "/congestion-controller"]),
            );
            add(
                "udp_relay_mode",
                get(&["/udp_relay_mode", "/udp-relay-mode"]),
            );
            format!("{}:{}", esc(required(uuid)?), esc(&pass))
        }
        "socks" | "http" | "https" | "naive" => {
            if scheme == "socks" {
                if tls {
                    return Err(WispError::UnsupportedTransport);
                }
                scheme = match kind {
                    "socks4" | "socks4a" => kind,
                    _ => match get(&["/version"]) {
                        "4" => "socks4",
                        "4a" => "socks4a",
                        "5" | "" => "socks5",
                        _ => return Err(invalid()),
                    },
                };
            } else if scheme == "naive" {
                scheme = if yes(&["/quic"]) {
                    "naive+quic"
                } else {
                    "naive+https"
                };
            } else if tls {
                scheme = "https";
            }
            if pass.is_empty() {
                esc(user)
            } else {
                format!("{}:{}", esc(user), esc(&pass))
            }
        }
        "wireguard" => {
            let mut local = val(&["/address", "/local_address", "/settings/address"]);
            if local.is_empty() {
                for ip in [get(&["/ip"]), get(&["/ipv6"])]
                    .into_iter()
                    .filter(|ip| !ip.is_empty())
                {
                    if !local.is_empty() {
                        local.push(',');
                    }
                    local.push_str(ip);
                    if !ip.contains('/') {
                        local.push_str(if ip.contains(':') { "/128" } else { "/32" });
                    }
                }
            }
            add("address", required(&local)?);
            add(
                "publickey",
                required(get(&[
                    "/peers/0/public_key",
                    "/peer_public_key",
                    "/public-key",
                    "/settings/peers/0/publicKey",
                ]))?,
            );
            add(
                "presharedkey",
                get(&[
                    "/peers/0/pre_shared_key",
                    "/pre_shared_key",
                    "/pre-shared-key",
                    "/settings/peers/0/preSharedKey",
                ]),
            );
            add(
                "reserved",
                &val(&["/peers/0/reserved", "/reserved", "/settings/reserved"]),
            );
            add(
                "allowedips",
                &val(&[
                    "/peers/0/allowed_ips",
                    "/allowed-ips",
                    "/settings/peers/0/allowedIPs",
                ]),
            );
            add("mtu", &val(&["/mtu", "/settings/mtu"]));
            add(
                "keepalive",
                &val(&[
                    "/peers/0/persistent_keepalive_interval",
                    "/persistent-keepalive",
                    "/settings/peers/0/keepAlive",
                ]),
            );
            esc(required(get(&[
                "/private_key",
                "/private-key",
                "/settings/secretKey",
            ]))?)
        }
        _ => esc(required(&pass)?),
    };
    let sep = if auth.is_empty() { "" } else { "@" };
    Ok(format!(
        "{scheme}://{auth}{sep}{addr}?{}#{}",
        q.finish(),
        esc(name)
    ))
}
