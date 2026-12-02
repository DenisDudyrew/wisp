use wisp_core::{
    parse_config, parse_subscription_content, singbox_full_config, singbox_smart_config,
};

#[test]
fn vless_reality_ws() {
    let uri = "vless://b831381d-6324-4d53-ad4f-8cda48b30811@example.com:443?security=reality&encryption=none&pbk=G0zkL2vJrS0sVN7W3cXy8hQ9mP1nT4wB6dF5uA2xC8g&fp=chrome&sid=6ba85179e30d4fc2&sni=www.microsoft.com&type=ws&path=%2Fws&host=cdn.example.com#%D0%91%D0%B5%D1%80%D0%BB%D0%B8%D0%BD%20%F0%9F%87%A9%F0%9F%87%AA";
    let cfg = parse_config(uri).expect("vless reality should parse");
    assert_eq!(cfg.protocol, "VLESS");
    assert_eq!(cfg.server, "example.com");
    assert_eq!(cfg.port, 443);
    assert_eq!(cfg.name, "Берлин 🇩🇪");

    let out: serde_json::Value = serde_json::from_str(&cfg.singbox_outbound).unwrap();
    assert_eq!(out["type"], "vless");
    assert_eq!(out["uuid"], "b831381d-6324-4d53-ad4f-8cda48b30811");
    assert_eq!(
        out["tls"]["reality"]["public_key"],
        "G0zkL2vJrS0sVN7W3cXy8hQ9mP1nT4wB6dF5uA2xC8g"
    );
    assert_eq!(out["tls"]["reality"]["short_id"], "6ba85179e30d4fc2");
    assert_eq!(out["tls"]["server_name"], "www.microsoft.com");
    assert_eq!(out["tls"]["utls"]["fingerprint"], "chrome");
    assert_eq!(out["transport"]["type"], "ws");
    assert_eq!(out["transport"]["path"], "/ws");
    assert_eq!(out["transport"]["headers"]["Host"], "cdn.example.com");
}

#[test]
fn vless_plain_tcp() {
    let uri =
        "vless://7c9e6679-7425-40de-944b-e07fc1f90ae7@1.2.3.4:443?security=none&type=tcp#plain";
    let cfg = parse_config(uri).unwrap();
    let out: serde_json::Value = serde_json::from_str(&cfg.singbox_outbound).unwrap();
    assert_eq!(out["type"], "vless");
    assert!(out.get("tls").is_none());
    assert!(out.get("transport").is_none());
}

#[test]
fn vmess_ws_tls() {
    // vmess:// base64 of JSON
    let payload = base64_encode(
        r#"{"v":"2","ps":"Амстердам","add":"nl.example.com","port":"443","id":"23ad6b10-8d1a-40f7-8ad0-e3e35cd38297","aid":"0","scy":"auto","net":"ws","type":"none","host":"cdn.nl.example.com","path":"/ray","tls":"tls","sni":"nl.example.com","alpn":"h2,http/1.1"}"#,
    );
    let uri = format!("vmess://{payload}");
    let cfg = parse_config(&uri).expect("vmess should parse");
    assert_eq!(cfg.protocol, "VMess");
    assert_eq!(cfg.name, "Амстердам");
    assert_eq!(cfg.server, "nl.example.com");
    assert_eq!(cfg.port, 443);

    let out: serde_json::Value = serde_json::from_str(&cfg.singbox_outbound).unwrap();
    assert_eq!(out["type"], "vmess");
    assert_eq!(out["security"], "auto");
    assert_eq!(out["tls"]["enabled"], true);
    assert_eq!(out["tls"]["alpn"], serde_json::json!(["h2", "http/1.1"]));
    assert_eq!(out["transport"]["type"], "ws");
}

#[test]
fn trojan_basic() {
    let uri =
        "trojan://p%40ssw0rd@tr.example.com:443?sni=tr.example.com&allowInsecure=0#trojan-node";
    let cfg = parse_config(uri).unwrap();
    assert_eq!(cfg.protocol, "Trojan");
    let out: serde_json::Value = serde_json::from_str(&cfg.singbox_outbound).unwrap();
    assert_eq!(out["password"], "p@ssw0rd");
    assert_eq!(out["tls"]["enabled"], true);
    assert_eq!(out["tls"]["server_name"], "tr.example.com");
}

#[test]
fn shadowsocks_sip002_b64_userinfo() {
    // ss://base64(method:password)@host:port#name
    let userinfo = base64_encode("aes-256-gcm:s3cret");
    let uri = format!("ss://{userinfo}@ss.example.com:8388#ss-node");
    let cfg = parse_config(&uri).unwrap();
    assert_eq!(cfg.protocol, "Shadowsocks");
    let out: serde_json::Value = serde_json::from_str(&cfg.singbox_outbound).unwrap();
    assert_eq!(out["method"], "aes-256-gcm");
    assert_eq!(out["password"], "s3cret");
    assert_eq!(out["server"], "ss.example.com");
    assert_eq!(out["server_port"], 8388);
}

#[test]
fn shadowsocks_plain_userinfo() {
    let uri = "ss://chacha20-ietf-poly1305:passw0rd@10.0.0.2:8389#plain-ss";
    let cfg = parse_config(uri).unwrap();
    let out: serde_json::Value = serde_json::from_str(&cfg.singbox_outbound).unwrap();
    assert_eq!(out["method"], "chacha20-ietf-poly1305");
    assert_eq!(out["password"], "passw0rd");
}

#[test]
fn shadowsocks_legacy_full_b64() {
    // ss://base64(method:password@host:port)#name
    let payload = base64_encode("aes-128-gcm:legacy-pass@legacy.example.com:8388");
    let uri = format!("ss://{payload}#legacy-node");
    let cfg = parse_config(&uri).unwrap();
    assert_eq!(cfg.name, "legacy-node");
    let out: serde_json::Value = serde_json::from_str(&cfg.singbox_outbound).unwrap();
    assert_eq!(out["method"], "aes-128-gcm");
    assert_eq!(out["password"], "legacy-pass");
    assert_eq!(out["server"], "legacy.example.com");
    assert_eq!(out["server_port"], 8388);
}

#[test]
fn hysteria2_with_obfs() {
    let uri = "hysteria2://my%20pass@hy.example.com:443?sni=hy.example.com&insecure=0&obfs=salamander&obfs-password=obfsPass#hy2-node";
    let cfg = parse_config(uri).unwrap();
    assert_eq!(cfg.protocol, "Hysteria2");
    let out: serde_json::Value = serde_json::from_str(&cfg.singbox_outbound).unwrap();
    assert_eq!(out["password"], "my pass");
    assert_eq!(out["obfs"]["type"], "salamander");
    assert_eq!(out["obfs"]["password"], "obfsPass");
    assert_eq!(out["tls"]["enabled"], true);
}

#[test]
fn hy2_alias() {
    let uri = "hy2://pass@hy2.example.com:8443#alias";
    let cfg = parse_config(uri).unwrap();
    assert_eq!(cfg.server, "hy2.example.com");
    assert_eq!(cfg.port, 8443);
}

#[test]
fn tuic_full() {
    let uri = "tuic://ca7788f8-1a37-4a38-a9c4-51dc08f7f0a8:tuicpass@tuic.example.com:443?congestion_control=bbr&alpn=h3&sni=tuic.example.com#tuic-node";
    let cfg = parse_config(uri).unwrap();
    assert_eq!(cfg.protocol, "TUIC");
    let out: serde_json::Value = serde_json::from_str(&cfg.singbox_outbound).unwrap();
    assert_eq!(out["uuid"], "ca7788f8-1a37-4a38-a9c4-51dc08f7f0a8");
    assert_eq!(out["password"], "tuicpass");
    assert_eq!(out["congestion_control"], "bbr");
    assert_eq!(out["tls"]["alpn"], serde_json::json!(["h3"]));
}

#[test]
fn subscription_base64_blob() {
    let list = concat!(
        "vless://7c9e6679-7425-40de-944b-e07fc1f90ae7@a.example.com:443?security=none&type=tcp#node-a\n",
        "trojan://pass@b.example.com:443#node-b\n",
        "ss://YWVzLTI1Ni1nY206cGFzcw@c.example.com:8388#node-c\n",
        "not a config line\n"
    );
    let blob = base64_encode(list);
    let cfgs = parse_subscription_content(&blob).unwrap();
    assert_eq!(cfgs.len(), 3);
    assert_eq!(cfgs[0].name, "node-a");
    assert_eq!(cfgs[1].name, "node-b");
    assert_eq!(cfgs[2].name, "node-c");
}

#[test]
fn subscription_plain_list() {
    let list = "vless://7c9e6679-7425-40de-944b-e07fc1f90ae7@a.example.com:443?security=none&type=tcp#a\ntrojan://pass@b.example.com:443#b";
    let cfgs = parse_subscription_content(list).unwrap();
    assert_eq!(cfgs.len(), 2);
}

#[test]
fn subscription_single_share_uri() {
    let uri = "hysteria2://password@hy.example.com:443?sni=hy.example.com#single";
    let configs = parse_subscription_content(uri).unwrap();
    assert_eq!(configs.len(), 1);
    assert_eq!(configs[0].protocol, "Hysteria2");
    assert_eq!(configs[0].server, "hy.example.com");
}

#[test]
fn subscription_empty_fails() {
    assert!(parse_subscription_content("   ").is_err());
    assert!(parse_subscription_content("random text without links").is_err());
}

#[test]
fn parser_rejects_oversized_profile_and_subscription_inputs() {
    let oversized_profile = format!("vless://{}", "a".repeat(64 * 1024));
    assert!(matches!(
        parse_config(&oversized_profile),
        Err(wisp_core::WispError::InputTooLarge)
    ));

    let oversized_subscription = "A".repeat(4 * 1024 * 1024 + 1);
    assert!(matches!(
        parse_subscription_content(&oversized_subscription),
        Err(wisp_core::WispError::InputTooLarge)
    ));
}

#[test]
fn subscription_rejects_more_than_512_profiles() {
    let uri = "trojan://pass@b.example.com:443#b";
    let subscription = std::iter::repeat_n(uri, 513).collect::<Vec<_>>().join("\n");
    assert!(matches!(
        parse_subscription_content(&subscription),
        Err(wisp_core::WispError::TooManyProfiles)
    ));
}

#[test]
fn smart_config_rejects_oversized_payload_and_rule_sets() {
    let uri = "trojan://pass@b.example.com:443#b";
    let oversized_profile = format!("{}{}", uri, "a".repeat(4 * 1024 * 1024));
    assert!(matches!(
        singbox_smart_config(
            vec![oversized_profile],
            uri.to_string(),
            "manual".into(),
            vec![],
            vec![],
            "utun9".into()
        ),
        Err(wisp_core::WispError::InputTooLarge)
    ));

    let too_many_domains = vec!["example.com".to_string(); 10_001];
    assert!(matches!(
        singbox_smart_config(
            vec![uri.to_string()],
            uri.to_string(),
            "manual".into(),
            too_many_domains,
            vec![],
            "utun9".into()
        ),
        Err(wisp_core::WispError::TooManyRouteDomains)
    ));
}

#[test]
fn unsupported_scheme_fails() {
    assert!(parse_config("wireguard://example.com:51820").is_err());
}

#[test]
fn full_config_has_tun_and_proxy() {
    let uri = "trojan://pass@b.example.com:443#b";
    let full = singbox_full_config(uri, "utun9").unwrap();
    let v: serde_json::Value = serde_json::from_str(&full).unwrap();
    assert_eq!(v["inbounds"][0]["type"], "tun");
    assert_eq!(v["route"]["final"], v["outbounds"][0]["tag"]);
    assert!(full.contains("\"trojan\""));
}

#[test]
fn smart_config_generates_urltest_and_preserves_manual_selection() {
    let a = "vless://7c9e6679-7425-40de-944b-e07fc1f90ae7@a.example.com:443?security=tls&sni=a.example.com#A";
    let b = "vless://7c9e6679-7425-40de-944b-e07fc1f90ae7@b.example.com:443?security=tls&sni=b.example.com#B";
    let auto: serde_json::Value = serde_json::from_str(
        &singbox_smart_config(
            vec![a.into(), b.into()],
            a.into(),
            "auto".into(),
            vec!["example.org".into()],
            vec!["example.net".into()],
            "utun".into(),
        )
        .unwrap(),
    )
    .unwrap();
    assert_eq!(auto["route"]["final"], "wisp-auto");
    assert_eq!(auto["outbounds"][2]["type"], "urltest");
    assert_eq!(
        auto["outbounds"][2]["outbounds"].as_array().unwrap().len(),
        2
    );
    assert_eq!(auto["outbounds"][2]["interrupt_exist_connections"], true);
    assert_eq!(auto["route"]["rules"][2]["domain_suffix"][0], "example.org");
    assert_eq!(auto["route"]["rules"][2]["outbound"], "direct");
    assert_eq!(auto["route"]["rules"][3]["outbound"], "wisp-auto");

    let manual: serde_json::Value = serde_json::from_str(
        &singbox_smart_config(
            vec![a.into(), b.into()],
            b.into(),
            "manual".into(),
            vec![],
            vec![],
            "utun".into(),
        )
        .unwrap(),
    )
    .unwrap();
    assert_eq!(manual["route"]["final"], parse_config(b).unwrap().id);
    assert!(manual["outbounds"]
        .as_array()
        .unwrap()
        .iter()
        .all(|o| o["type"] != "urltest"));
}

#[test]
fn smart_config_exposes_clash_api_and_urltest() {
    let a = "vless://7c9e6679-7425-40de-944b-e07fc1f90ae7@a.example.com:443?security=tls&sni=a.example.com#A";
    let b = "vless://7c9e6679-7425-40de-944b-e07fc1f90ae7@b.example.com:443?security=tls&sni=b.example.com#B";
    let auto: serde_json::Value = serde_json::from_str(
        &singbox_smart_config(
            vec![a.into(), b.into()],
            a.into(),
            "auto".into(),
            vec![],
            vec![],
            "utun".into(),
        )
        .unwrap(),
    )
    .unwrap();
    assert_eq!(
        auto["experimental"]["clash_api"]["external_controller"],
        "127.0.0.1:19090"
    );
    assert_eq!(auto["outbounds"][2]["type"], "urltest");
    assert_eq!(auto["route"]["final"], "wisp-auto");

    let full: serde_json::Value =
        serde_json::from_str(&singbox_full_config(a, "utun").unwrap()).unwrap();
    assert_eq!(
        full["experimental"]["clash_api"]["external_controller"],
        "127.0.0.1:19090"
    );
    assert!(full["outbounds"]
        .as_array()
        .unwrap()
        .iter()
        .all(|o| o["type"] != "urltest"));
}

#[test]
fn smart_config_rejects_malformed_route_domains() {
    let node = "vless://7c9e6679-7425-40de-944b-e07fc1f90ae7@a.example.com:443?security=tls&sni=a.example.com#A";
    let result = singbox_smart_config(
        vec![node.into()],
        node.into(),
        "auto".into(),
        vec!["bad..domain".into()],
        vec![],
        "utun".into(),
    );
    assert!(result.is_err());
}

fn base64_encode(input: &str) -> String {
    use base64::Engine;
    base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(input.as_bytes())
}
