#!/bin/bash
# Сборка Rust-ядра wisp-core + генерация Swift-биндингов (uniffi).
# Выход:
#   macos/Frameworks/libwisp_core.a          — статическая библиотека (arm64)
#   macos/Frameworks/wisp_coreFFI/           — module map + header для Swift
#   macos/Generated/wisp_core.swift          — сгенерированные биндинги
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CORE="$ROOT/core"
MACOS="$ROOT/macos"

export PATH="$HOME/.cargo/bin:/opt/homebrew/opt/rustup/bin:$PATH"

echo "==> cargo build --release (aarch64-apple-darwin)"
cd "$CORE"
cargo build --locked --release --target aarch64-apple-darwin

mkdir -p "$MACOS/Frameworks/wisp_coreFFI" "$MACOS/Generated"

echo "==> uniffi-bindgen generate (swift)"
uniffi-bindgen generate \
    --library "$CORE/target/aarch64-apple-darwin/release/libwisp_core.dylib" \
    --language swift \
    --out-dir "$MACOS/Generated"

cp "$CORE/target/aarch64-apple-darwin/release/libwisp_core.a" "$MACOS/Frameworks/"
cp "$MACOS/Generated/wisp_coreFFI.h" "$MACOS/Frameworks/wisp_coreFFI/"
cp "$MACOS/Generated/wisp_coreFFI.modulemap" "$MACOS/Frameworks/wisp_coreFFI/module.modulemap"

echo "==> done:"
ls -la "$MACOS/Frameworks/" "$MACOS/Frameworks/wisp_coreFFI/" | grep -v '^total\|^d'
