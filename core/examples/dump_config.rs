// Dev-утилита для диагностики: читает URI из stdin (по одному на строку)
// и печатает production-конфиг sing-box, сгенерированный wisp-core.
// Не входит в релизную сборку приложения.
use std::io::Read;

fn main() {
    let mut input = String::new();
    std::io::stdin().read_to_string(&mut input).unwrap();
    let uris: Vec<String> = input
        .lines()
        .map(|line| line.trim().to_string())
        .filter(|line| !line.is_empty())
        .collect();
    if uris.is_empty() {
        eprintln!("usage: dump_config < uris.txt   (один URI на строку; --smart для группы)");
        std::process::exit(2);
    }
    if std::env::args().any(|arg| arg == "--smart") {
        let selected = uris.first().cloned().unwrap_or_default();
        match wisp_core::singbox_smart_config(
            uris,
            selected,
            "auto".into(),
            vec![],
            vec![],
            "utun9".into(),
        ) {
            Ok(json) => println!("{}", json),
            Err(e) => {
                eprintln!("error: {:?}", e);
                std::process::exit(1);
            }
        }
    } else {
        for uri in uris {
            match wisp_core::singbox_full_config(&uri, "utun9".into()) {
                Ok(json) => println!("{}", json),
                Err(e) => {
                    eprintln!("error: {:?}", e);
                    std::process::exit(1);
                }
            }
        }
    }
}
