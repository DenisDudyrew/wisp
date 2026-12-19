#[test]
fn import_300_distinct_servers() {
    let source = (0..300)
        .map(|n| format!("trojan://demo@node-{n}.example.org:443#server-{n}"))
        .collect::<Vec<_>>()
        .join("\n");
    let configs = wisp_core::parse_subscription_content(&source).unwrap();
    assert_eq!(configs.len(), 300);
    let hosts: std::collections::HashSet<_> = configs.iter().map(|c| &c.server).collect();
    assert_eq!(hosts.len(), 300);
}
