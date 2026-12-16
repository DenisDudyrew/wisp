use crate::{limits, normalize_route_domains, WispError};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::net::IpAddr;

#[derive(Clone, uniffi::Record)]
pub struct RoutingPolicy {
    pub mode: String,
    pub allow_lan: bool,
    pub direct_domains: Vec<String>,
    pub proxy_domains: Vec<String>,
    pub region: String,
}

#[derive(uniffi::Record, Debug)]
pub struct RouteDecision {
    pub through_vpn: bool,
    pub reason: String,
    pub matched: String,
    pub conflicting_direct: Option<String>,
    pub depends_on_ip: bool,
}

#[derive(Deserialize)]
struct Source<T> {
    version: u8,
    rules: [T; 1],
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct Sites {
    domain: Vec<String>,
    domain_suffix: Vec<String>,
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct Networks {
    ip_cidr: Vec<String>,
}

#[derive(Deserialize, Serialize)]
struct Region {
    sites: Sites,
    networks: Networks,
}

fn invalid() -> WispError {
    WispError::InvalidUri("invalid routing policy or regional list".into())
}

fn decode<T: serde::de::DeserializeOwned>(input: &str) -> Result<T, WispError> {
    if input.len() > 1024 * 1024 {
        return Err(WispError::InputTooLarge);
    }
    serde_json::from_str(input).map_err(|_| invalid())
}

impl Region {
    fn validate(&self) -> Result<(), WispError> {
        let sites = &self.sites;
        if sites.domain_suffix.len() < 100
            || sites.domain_suffix.len() + sites.domain.len() > 10000
            || !sites.domain_suffix.iter().any(|d| d == "ru")
            || !sites.domain_suffix.iter().any(|d| d == "xn--p1ai")
        {
            return Err(invalid());
        }
        // Reject an unexpected whole-TLD bypass in a remote update.
        let regional_tlds = [
            "ru",
            "su",
            "xn--p1ai",
            "xn--p1acf",
            "xn--d1acj3b",
            "xn--c1avg",
            "xn--80aswg",
            "xn--80asehdb",
            "xn--80adxhks",
            "tatar",
            "moscow",
            "yandex",
        ];
        if sites
            .domain_suffix
            .iter()
            .any(|d| !d.contains('.') && !regional_tlds.contains(&d.as_str()))
        {
            return Err(invalid());
        }
        for list in [&sites.domain, &sites.domain_suffix] {
            if normalize_route_domains(list.clone())? != *list {
                return Err(invalid());
            }
        }
        let mut v4 = 0;
        let mut v6 = 0;
        for cidr in &self.networks.ip_cidr {
            let (ip, bits) = cidr.split_once('/').ok_or_else(invalid)?;
            let bits = bits.parse::<u32>().map_err(|_| invalid())?;
            let address = ip.parse::<IpAddr>().map_err(|_| invalid())?;
            if format!("{address}/{bits}") != *cidr {
                return Err(invalid());
            }
            match address {
                IpAddr::V4(a)
                    if (10..=32).contains(&bits) && u32::from(a).trailing_zeros() >= 32 - bits =>
                {
                    v4 += 1
                }
                IpAddr::V6(a)
                    if (20..=128).contains(&bits)
                        && u128::from(a).trailing_zeros() >= 128 - bits =>
                {
                    v6 += 1
                }
                _ => return Err(invalid()),
            }
        }
        if v4 < 1000 || v6 < 100 || v4 + v6 > 40000 {
            return Err(invalid());
        }
        Ok(())
    }
}

/// A single cache entry prevents mixing generations after a partial update.
#[uniffi::export]
pub fn compile_russian_lists(domains: String, addresses: String) -> Result<String, WispError> {
    let Source {
        version: dv,
        rules: [sites],
    } = decode(&domains)?;
    let Source {
        version: av,
        rules: [networks],
    } = decode(&addresses)?;
    if dv != 2 || av != 2 {
        return Err(invalid());
    }
    let region = Region { sites, networks };
    region.validate()?;
    let encoded = serde_json::to_string(&region).map_err(|_| invalid())?;
    if encoded.len() > 1024 * 1024 {
        return Err(WispError::InputTooLarge);
    }
    Ok(encoded)
}

#[uniffi::export]
pub fn valid_russian_lists(region: String) -> bool {
    decode::<Region>(&region).and_then(|r| r.validate()).is_ok()
}

struct Group {
    reason: &'static str,
    vpn: bool,
    suffix: Vec<String>,
    exact: Vec<String>,
}

impl Group {
    fn matches(&self, domain: &str) -> Option<String> {
        self.exact
            .iter()
            .find(|d| *d == domain)
            .or_else(|| {
                self.suffix
                    .iter()
                    .filter(|d| {
                        domain == *d
                            || domain
                                .strip_suffix(d.as_str())
                                .is_some_and(|p| p.ends_with('.'))
                    })
                    .max_by_key(|d| d.len())
            })
            .cloned()
    }
}

pub(crate) struct Plan {
    groups: Vec<Group>,
    networks: Vec<String>,
    lan: bool,
    default_vpn: bool,
}

impl RoutingPolicy {
    pub(crate) fn plan(self) -> Result<Plan, WispError> {
        if self.proxy_domains.len() > limits::MAX_ROUTE_DOMAINS
            || self.direct_domains.len() > limits::MAX_ROUTE_DOMAINS
        {
            return Err(WispError::TooManyRouteDomains);
        }
        let mut groups = vec![];
        let mut networks = vec![];
        if self.mode != "all" {
            let suffix = normalize_route_domains(self.proxy_domains)?;
            if self.mode == "selected" && suffix.is_empty() {
                return Err(invalid());
            }
            groups.push(Group {
                reason: "alwaysVPN",
                vpn: true,
                suffix,
                // Smart Engine must never verify the tunnel via the direct fallback.
                exact: vec!["www.gstatic.com".into(), "cp.cloudflare.com".into()],
            });
        }
        match self.mode.as_str() {
            "all" | "selected" => (),
            "custom" => groups.push(Group {
                reason: "direct",
                vpn: false,
                suffix: normalize_route_domains(self.direct_domains)?,
                exact: vec![],
            }),
            "russia" => {
                let sites = if self.region.is_empty() {
                    Sites {
                        domain: vec![],
                        domain_suffix: vec!["ru".into(), "su".into(), "xn--p1ai".into()],
                    }
                } else {
                    let region: Region = decode(&self.region)?;
                    region.validate()?;
                    networks = region.networks.ip_cidr;
                    region.sites
                };
                groups.push(Group {
                    reason: "russia",
                    vpn: false,
                    suffix: sites.domain_suffix,
                    exact: sites.domain,
                });
            }
            _ => return Err(invalid()),
        }
        if self.allow_lan {
            groups.push(Group {
                reason: "lan",
                vpn: false,
                suffix: vec!["local".into(), "home.arpa".into()],
                exact: vec![],
            });
        }
        Ok(Plan {
            groups,
            networks,
            lan: self.allow_lan,
            default_vpn: self.mode != "selected",
        })
    }
}

#[uniffi::export]
pub fn preview_domain(policy: RoutingPolicy, domain: String) -> Result<RouteDecision, WispError> {
    let plan = policy.plan()?;
    let domain = normalize_route_domains(vec![domain])?
        .pop()
        .ok_or_else(invalid)?;
    if domain.parse::<IpAddr>().is_ok() {
        return Err(invalid());
    }
    let mut hits = plan
        .groups
        .iter()
        .filter_map(|g| g.matches(&domain).map(|d| (g, d)));
    let first = hits.next();
    let vpn = first.as_ref().map_or(plan.default_vpn, |(g, _)| g.vpn);
    Ok(RouteDecision {
        through_vpn: vpn,
        reason: first.as_ref().map_or("default", |(g, _)| g.reason).into(),
        matched: first.as_ref().map(|(_, d)| d.clone()).unwrap_or_default(),
        conflicting_direct: if vpn {
            hits.find(|(g, _)| !g.vpn).map(|(_, d)| d)
        } else {
            None
        },
        depends_on_ip: first.is_none()
            && (!plan.networks.is_empty() || plan.lan || !plan.default_vpn),
    })
}

impl Plan {
    pub(crate) fn apply(self, root: &mut Value) {
        let vpn = root["route"]["final"].clone();
        let direct_dns = root["dns"]["servers"][1]["tag"].clone();
        let mut dns = vec![];
        let rules = root["route"]["rules"].as_array_mut().unwrap();
        for group in self.groups {
            if group.suffix.is_empty() && group.exact.is_empty() {
                continue;
            }
            let mut matcher = json!({"action":"route"});
            if !group.suffix.is_empty() {
                matcher["domain_suffix"] = json!(group.suffix);
            }
            if !group.exact.is_empty() {
                matcher["domain"] = json!(group.exact);
            }
            let mut lookup = matcher.clone();
            lookup["server"] = if group.vpn {
                json!("remote")
            } else {
                direct_dns.clone()
            };
            dns.push(lookup);
            matcher["outbound"] = if group.vpn {
                vpn.clone()
            } else {
                json!("direct")
            };
            rules.push(matcher);
        }
        if self.lan || !self.default_vpn {
            let outbound = if self.lan { json!("direct") } else { vpn };
            rules.push(json!({"ip_is_private": true, "action": "route", "outbound": outbound}));
        }
        if !self.networks.is_empty() {
            rules.push(json!({"ip_cidr":self.networks,"action":"route","outbound":"direct"}));
        }
        if !self.default_vpn {
            // Clash exposes route.final as GLOBAL.now. Keep the selected exit
            // observable to Smart Engine and route unmatched TUN traffic here.
            rules.push(json!({"inbound": "tun-in", "action": "route", "outbound": "direct"}));
            root["dns"]["final"] = direct_dns;
        }
        root["dns"]["rules"] = json!(dns);
        root["dns"]["reverse_mapping"] = json!(true);
        root["dns"]["strategy"] = json!("prefer_ipv4");
    }
}

/// Validate the draft before saving it. Two suffixes overlap when either
/// is a label-aligned ancestor of the other. Return a concrete example.
#[uniffi::export]
pub fn routing_conflict(policy: RoutingPolicy) -> Result<Option<String>, WispError> {
    use std::collections::HashSet;
    let plan = policy.plan()?;
    let mut direct = HashSet::new();
    let mut vpn = HashSet::new();
    for group in &plan.groups {
        let target = if group.vpn { &mut vpn } else { &mut direct };
        target.extend(group.suffix.iter().map(String::as_str));
    }
    fn covered(mut host: &str, set: &HashSet<&str>) -> bool {
        loop {
            if set.contains(host) {
                return true;
            }
            match host.split_once('.') {
                Some((_, parent)) => host = parent,
                None => return false,
            }
        }
    }
    for group in &plan.groups {
        let other = if group.vpn { &direct } else { &vpn };
        for host in group.suffix.iter().chain(&group.exact) {
            if covered(host, other) {
                return Ok(Some(host.clone()));
            }
        }
    }
    Ok(None)
}
