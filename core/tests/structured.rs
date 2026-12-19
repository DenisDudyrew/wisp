use base64::{engine::general_purpose::STANDARD, Engine};
use serde_json::{json, Value};
use wisp_core::{parse_config, parse_subscription_report, singbox_smart_config, WispError};

const CLASH: &str = include_str!("subscriptions/mihomo.yaml");
const SING: &str = include_str!("subscriptions/sing-box.json");
const XRAY: &str = include_str!("subscriptions/xray.json");

#[test]
fn formats_survive_storage_and_smart_mode() {
    for (source, count) in [(CLASH, 11), (SING, 13), (XRAY, 8)] {
        let r = parse_subscription_report(source).unwrap();
        assert_eq!(r.configs.len(), count, "{:?}", r.skipped);
        assert_eq!(
            r.skipped.invalid + r.skipped.unsupported_scheme + r.skipped.unsupported_transport,
            0
        );
        let encoded = parse_subscription_report(&STANDARD.encode(source)).unwrap();
        let mut links = vec![];
        for (c, b) in r.configs.iter().zip(encoded.configs) {
            assert_eq!(c.id, b.id);
            assert_eq!(
                parse_config(&c.raw_uri).unwrap().singbox_outbound,
                c.singbox_outbound
            );
            links.push(c.raw_uri.clone());
        }
        let selected = links[0].clone();
        singbox_smart_config(
            links,
            selected,
            "auto".into(),
            vec![],
            vec![],
            "utun9".into(),
        )
        .unwrap();
    }
}

#[test]
fn preserves_transport_auth_tls_and_reality() {
    let out = |s: &str, i: usize| {
        serde_json::from_str::<Value>(
            &parse_subscription_report(s).unwrap().configs[i].singbox_outbound,
        )
        .unwrap()
    };
    assert_eq!(out(CLASH, 0)["transport"]["path"], "/test?q=1");
    assert_eq!(out(CLASH, 1)["transport"]["service_name"], "test");
    assert_eq!(out(CLASH, 2)["password"], "a:@+#&%");
    assert_eq!(out(CLASH, 3)["password"], "a:@+#&%");
    assert_eq!(out(CLASH, 4)["obfs"]["password"], "p+&=");
    assert_eq!(out(CLASH, 6)["server"], "2001:db8::1");
    let xray = parse_subscription_report(XRAY).unwrap();
    let vless = xray
        .configs
        .iter()
        .position(|c| c.protocol == "VLESS")
        .unwrap();
    assert_eq!(
        out(XRAY, vless)["tls"]["reality"]["short_id"],
        "6ba85179e30d4fc2"
    );
    assert_eq!(out(SING, 8)["quic"], true);
}

#[test]
fn deduplicates_and_rejects_unsupported_or_malformed_nodes() {
    let r = parse_subscription_report(
        r#"{"outbounds":[
 {"type":"socks","server":"example.org","server_port":1080},
 {"type":"socks","server":"example.org","server_port":1080,"tag":"alias"},
 {"type":"trojan","server":"example.org","server_port":0},
 {"type":"vless","server":"example.org","server_port":443,"transport":{"type":"xhttp"}},
 {"type":"http","detour":"chain"},
 {"type":"unknown"},
 {"type":"direct"}]}"#,
    )
    .unwrap();
    assert_eq!(r.configs.len(), 1);
    assert_eq!(
        (
            r.skipped.invalid,
            r.skipped.unsupported_transport,
            r.skipped.unsupported_scheme
        ),
        (1, 2, 1)
    );
    let many: Vec<_> = (1..=513)
        .map(|port| json!({"type":"socks","server":"example.org","server_port":port}))
        .collect();
    assert!(matches!(
        parse_subscription_report(&json!(many).to_string()),
        Err(WispError::TooManyProfiles)
    ));
    assert!(parse_subscription_report("proxies: [broken").is_err());
}

#[test]
fn expands_xray_servers_and_accounts() {
    let source = json!({"outbounds":[{"protocol":"socks","settings":{"servers":[
    {"address":"one.example","port":1080,"users":[{"user":"a","pass":"1"},{"user":"b","pass":"2"}]},
    {"address":"two.example","port":1081}
    ]}}]});
    let r = parse_subscription_report(&source.to_string()).unwrap();
    assert_eq!(r.configs.len(), 3);
    assert_eq!(r.configs[2].server, "two.example");
    assert_ne!(r.configs[0].id, r.configs[1].id);
}

#[test]
#[ignore = "requires a locally built sing-box; run scripts/check-protocol-configs.sh"]
fn check_structured_with_sing_box() {
    use std::{
        io::Write,
        process::{Command, Stdio},
    };
    fn check(json: String) {
        let mut child = Command::new("../macos/Frameworks/sing-box")
            .args(["check", "-c", "stdin"])
            .stdin(Stdio::piped())
            .spawn()
            .unwrap();
        child
            .stdin
            .take()
            .unwrap()
            .write_all(json.as_bytes())
            .unwrap();
        assert!(child.wait().unwrap().success());
    }
    for source in [CLASH, SING, XRAY] {
        let mut links = vec![];
        for cfg in parse_subscription_report(source).unwrap().configs {
            check(wisp_core::singbox_full_config(&cfg.raw_uri, "utun9").unwrap());
            links.push(cfg.raw_uri);
        }
        let selected = links[0].clone();
        check(
            singbox_smart_config(
                links,
                selected,
                "auto".into(),
                vec![],
                vec![],
                "utun9".into(),
            )
            .unwrap(),
        );
    }
}

#[test]
fn clash_anchor_and_xray_title() {
    let source = "defaults: &base {type: socks5, server: example.org, port: 1080}\nproxies:\n  - {<<: *base, name: Europe}";
    let r = parse_subscription_report(source).unwrap();
    assert_eq!(r.configs[0].name, "Europe");
    let r = parse_subscription_report(r#"{"remarks":"City","outbounds":[{"protocol":"http","tag":"proxy","settings":{"servers":[{"address":"example.org","port":8080}]}},{"protocol":"freedom"}]}"#).unwrap();
    assert_eq!(r.configs[0].name, "City");
}

#[test]
fn location_name_wins_over_balancer_tag() {
    let source = json!([
        {"remarks":"Auto","outbounds":[
            {"protocol":"socks","tag":"internal1","settings":{"address":"one.example","port":1080}},
            {"protocol":"socks","tag":"internal2","settings":{"address":"two.example","port":1080}}
        ]},
        {"remarks":"Berlin","outbounds":[{"protocol":"socks","tag":"proxy","settings":{"address":"two.example","port":1080}},{"protocol":"freedom"}]}
    ]);
    let r = parse_subscription_report(&source.to_string()).unwrap();
    assert_eq!(r.configs.len(), 2);
    assert_eq!(
        r.configs
            .iter()
            .find(|c| c.server == "two.example")
            .unwrap()
            .name,
        "Berlin"
    );
}

#[test]
fn format_union_keeps_new_servers_and_credentials_for_an_existing_protocol() {
    let primary = "socks5://a:p@example.org:1080#Primary\nsocks5://a:p@example.org:1080#Alias";
    let alternate = r#"{"outbounds":[
        {"type":"socks","tag":"Duplicate","server":"example.org","server_port":1080,"username":"a","password":"p"},
        {"type":"socks","tag":"Other","server":"example.org","server_port":1080,"username":"a","password":"other"},
        {"type":"socks","tag":"New","server":"example.org","server_port":1081}
    ]}"#;
    let report = wisp_core::merge_subscription_formats(vec![
        primary.into(),
        alternate.into(),
        primary.into(),
        "proxies: [".into(),
    ])
    .unwrap();
    assert_eq!(
        report
            .configs
            .iter()
            .map(|p| p.name.as_str())
            .collect::<Vec<_>>(),
        ["Primary", "Other", "New"]
    );
    let recovered = wisp_core::merge_subscription_formats(vec![
        "<html></html>".into(),
        CLASH.into(),
        SING.into(),
        XRAY.into(),
    ])
    .unwrap();
    assert!(recovered.configs.len() > 13);
    assert!(wisp_core::merge_subscription_formats(vec!["unusable".into()]).is_err());
}
