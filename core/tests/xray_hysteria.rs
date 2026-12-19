use serde_json::{json, Value};
use wisp_core::{parse_subscription_report, singbox_full_config};

fn profile() -> Value {
    json!({"remarks":"Test #1","outbounds":[{
        "protocol":"hysteria","settings":{"version":2,"address":"example.org","port":20443},
        "streamSettings":{"network":"hysteria","security":"tls",
            "hysteriaSettings":{"version":2,"auth":"user:p@ss+%#"},
            "tlsSettings":{"serverName":"example.net","alpn":["h3"]},
            "finalmask":{"udp":[{"type":"salamander","settings":{"password":"a&b+c"}}]}}
    }]})
}

#[test]
fn xray_roundtrip_and_deduplication() {
    let mut renamed = profile();
    renamed["remarks"] = json!("Another");
    let r = parse_subscription_report(&json!([profile(), renamed]).to_string()).unwrap();
    assert_eq!(r.configs.len(), 1);
    let c = &r.configs[0];
    assert_eq!(c.name, "Test #1");
    assert_eq!(c.port, 20443);
    let config: Value =
        serde_json::from_str(&singbox_full_config(&c.raw_uri, "utun9").unwrap()).unwrap();
    let out = &config["outbounds"][0];
    assert_eq!(out["type"], "hysteria2");
    assert_eq!(out["password"], "user:p@ss+%#");
    assert_eq!(out["tls"]["server_name"], "example.net");
    assert_eq!(out["obfs"]["password"], "a&b+c");
}

#[test]
fn rejects_incompatible_xray_profiles() {
    for (path, value) in [
        ("/settings/version", json!(1)),
        ("/settings/address", json!("host?insecure=1")),
        ("/streamSettings/finalmask/udp/0/type", json!("unknown")),
        ("/streamSettings/hysteriaSettings/auth", json!("")),
    ] {
        let mut p = profile();
        *p["outbounds"][0].pointer_mut(path).unwrap() = value;
        assert!(parse_subscription_report(&p.to_string()).is_err());
    }
}

#[test]
fn gecko_in_clash_and_packet_sized_xray() {
    let mut xray = profile();
    xray["outbounds"][0]["streamSettings"]["finalmask"]["udp"][0]["settings"]["packetSize"] =
        json!("500-1000");
    let yaml="proxies: [{type: hysteria2, server: example.org, port: 20443, password: test, obfs: gecko, obfs-password: salt}]";
    for source in [xray.to_string(), yaml.to_owned()] {
        let r = parse_subscription_report(&source).unwrap();
        let out: Value = serde_json::from_str(&r.configs[0].singbox_outbound).unwrap();
        assert_eq!(out["obfs"]["type"], "gecko");
    }
}
