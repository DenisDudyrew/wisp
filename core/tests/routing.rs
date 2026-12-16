use serde_json::{json, Value};
use wisp_core::{
    compile_russian_lists, preview_domain, routed_config, valid_russian_lists, RoutingPolicy,
};

fn policy(mode: &str) -> RoutingPolicy {
    RoutingPolicy {
        mode: mode.into(),
        allow_lan: false,
        direct_domains: vec!["example.org".into(), "bank.ru".into()],
        proxy_domains: vec![".Safe.Example.Org.".into(), "bank.ru".into()],
        region: String::new(),
    }
}

fn config(p: RoutingPolicy, tun: &str) -> Value {
    let node = "socks5://proxy.example:1080";
    serde_json::from_str(
        &routed_config(
            vec![node.into(), "socks5://other.example:1080".into()],
            node.into(),
            "ranked".into(),
            p,
            tun.into(),
        )
        .unwrap(),
    )
    .unwrap()
}

#[test]
fn preview_and_dns_agree_with_priority_and_label_boundaries() {
    let p = policy("custom");
    let hit = preview_domain(p.clone(), "WWW.safe.example.org.".into()).unwrap();
    assert!(hit.through_vpn);
    assert_eq!(hit.matched, "safe.example.org");
    assert_eq!(hit.conflicting_direct.as_deref(), Some("example.org"));
    assert!(
        !preview_domain(p.clone(), "unsafe.example.org".into())
            .unwrap()
            .through_vpn
    );
    assert!(
        preview_domain(p.clone(), "badexample.org".into())
            .unwrap()
            .through_vpn
    );
    for (tun, direct) in [("utun9", "bootstrap"), ("", "local")] {
        let cfg = config(p.clone(), tun);
        let route = &cfg["route"]["rules"];
        let dns = &cfg["dns"]["rules"];
        for i in 0..2 {
            assert_eq!(route[i + 2]["domain_suffix"], dns[i]["domain_suffix"]);
        }
        assert_eq!(route[2]["outbound"], "wisp-ranked");
        assert_eq!(route[3]["outbound"], "direct");
        assert_eq!(dns[0]["server"], "remote");
        assert_eq!(dns[1]["server"], direct);
    }
}

#[test]
fn selected_keeps_probes_and_remote_dns_on_vpn() {
    let p = policy("selected");
    let cfg = config(p.clone(), "utun9");
    assert_eq!(cfg["route"]["final"], "wisp-ranked");
    assert_eq!(
        cfg["route"]["rules"][4]["inbound"],
        cfg["inbounds"][0]["tag"]
    );
    assert_eq!(cfg["route"]["rules"][4]["outbound"], "direct");
    assert_eq!(cfg["dns"]["final"], "bootstrap");
    assert_eq!(cfg["dns"]["servers"][0]["detour"], "wisp-ranked");
    assert_eq!(cfg["route"]["rules"][3]["outbound"], "wisp-ranked");
    for name in ["www.gstatic.com", "cp.cloudflare.com", "a.bank.ru"] {
        assert!(preview_domain(p.clone(), name.into()).unwrap().through_vpn);
    }
    assert!(!preview_domain(p, "example.org".into()).unwrap().through_vpn);
}

#[test]
fn all_ignores_saved_lists_and_lan_is_independent() {
    for mode in ["all", "custom", "russia", "selected"] {
        let mut p = policy(mode);
        if mode == "all" {
            assert!(
                preview_domain(p.clone(), "example.org".into())
                    .unwrap()
                    .through_vpn
            );
            assert_eq!(
                config(p.clone(), "")["route"]["rules"]
                    .as_array()
                    .unwrap()
                    .len(),
                2
            );
        }
        p.allow_lan = true;
        assert_eq!(
            preview_domain(p.clone(), "printer.local".into())
                .unwrap()
                .reason,
            "lan"
        );
        let cfg = config(p, "");
        assert!(cfg["route"]["rules"]
            .as_array()
            .unwrap()
            .iter()
            .any(|r| r["ip_is_private"] == true && r["outbound"] == "direct"));
    }
}

#[test]
fn regional_routing_requires_opt_in_and_respects_idn_and_overrides() {
    for mode in ["all", "custom", "russia"] {
        let p = policy(mode);
        assert_eq!(
            preview_domain(p.clone(), "пример.рф".into())
                .unwrap()
                .through_vpn,
            mode != "russia"
        );
        assert!(preview_domain(p, "pay.bank.ru".into()).unwrap().through_vpn);
    }
}

#[test]
fn invalid_settings_never_create_a_direct_default() {
    let mut empty = policy("selected");
    empty.proxy_domains.clear();
    assert!(preview_domain(empty, "example.org".into()).is_err());
    assert!(preview_domain(policy("typo"), "example.org".into()).is_err());
    for domain in ["", "https://example.org", "bad..org", "127.0.0.1"] {
        assert!(preview_domain(policy("custom"), domain.into()).is_err());
    }
}

#[test]
fn only_complete_dual_stack_snapshots_can_replace_the_cache() {
    let mut suffix: Vec<_> = (0..100).map(|i| format!("d{i}.example")).collect();
    suffix.extend(["ru".into(), "xn--p1ai".into()]);
    let sites = json!({"version":2,"rules":[{"domain":["exact.example"],"domain_suffix":suffix}]});
    let mut networks: Vec<_> = (0..1000)
        .map(|i| format!("11.{}.{}.0/24", i / 256, i % 256))
        .collect();
    let source = |items: &[String]| json!({"version":2,"rules":[{"ip_cidr":items}]}).to_string();
    assert!(compile_russian_lists(sites.to_string(), source(&networks)).is_err());
    networks.extend((1..=100).map(|i| format!("2001:db8:{i:x}::/48")));
    let region = compile_russian_lists(sites.to_string(), source(&networks)).unwrap();
    assert!(valid_russian_lists(region.clone()));
    assert!(!valid_russian_lists(region[..100].into()));
    let mut p = policy("russia");
    p.region = region;
    assert!(
        !preview_domain(p.clone(), "exact.example".into())
            .unwrap()
            .through_vpn
    );
    let miss = preview_domain(p.clone(), "other.exact.example".into()).unwrap();
    assert!(miss.through_vpn && miss.depends_on_ip);
    let cfg = config(p, "");
    assert_eq!(cfg["route"]["rules"][4]["ip_cidr"], json!(networks));
    networks.push("0.0.0.0/0".into());
    assert!(compile_russian_lists(sites.to_string(), source(&networks)).is_err());
}

#[test]
fn draft_overlap_is_symmetric_and_label_aligned() {
    use wisp_core::routing_conflict;
    let mut p = policy("custom");
    p.proxy_domains = vec!["Example.org".into()];
    p.direct_domains = vec!["login.example.org".into()];
    assert_eq!(
        routing_conflict(p.clone()).unwrap().as_deref(),
        Some("login.example.org")
    );
    std::mem::swap(&mut p.proxy_domains, &mut p.direct_domains);
    assert_eq!(
        routing_conflict(p.clone()).unwrap().as_deref(),
        Some("login.example.org")
    );
    p.direct_domains = vec!["ample.org".into()];
    assert_eq!(routing_conflict(p).unwrap(), None);
}
