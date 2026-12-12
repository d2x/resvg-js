#!/usr/bin/env bash
# Build wasm/index_bg.wasm from source with a locked, vendored dependency tree.
#
#  - Rust deps come only from Cargo.lock (checksummed); git patches are pinned
#    to full commit SHAs in Cargo.toml.
#  - wasm-bindgen-cli 0.2.92 is compiled from its crates.io source (sha256
#    pinned below, built with its own published Cargo.lock) instead of using a
#    prebuilt binary from wasm-pack.
#  - All compilation (build scripts, proc-macros) runs with networking
#    disabled via `unshare -rn` when available.
#  - No wasm-opt / binaryen step; no yarn/npm. The JS glue in wasm/*.js|mjs is
#    unchanged and matches this binary's import/export names exactly.
#  - Local paths are remapped so the output does not embed them and is
#    reproducible across machines.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$ROOT/target/wasm-build"
WBG_VERSION=0.2.92
WBG_SHA256=08f61e21873f51e3059a8c7c3eef81ede7513d161cfc60751c7b2ffa6ed28270
TOOLCHAIN=1.88.0
TARGET=wasm32-unknown-unknown

if unshare -rn true 2>/dev/null; then
  OFFLINE=(unshare -rn --)
else
  echo "warning: 'unshare -rn' unavailable; building without network isolation" >&2
  OFFLINE=()
fi

cd "$ROOT"
mkdir -p "$WORK"
rustup target add --toolchain "$TOOLCHAIN" "$TARGET" >/dev/null

echo "==> Vendoring locked dependencies (network)"
rm -rf "$WORK/vendor"
cargo +"$TOOLCHAIN" vendor --locked --versioned-dirs "$WORK/vendor" >"$WORK/vendor.toml"

WBG="$WORK/wasm-bindgen-cli-$WBG_VERSION"
WBG_BIN="$WBG/target/release/wasm-bindgen"
if [ ! -x "$WBG_BIN" ]; then
  echo "==> Fetching wasm-bindgen-cli $WBG_VERSION source (network)"
  crate="$WORK/wasm-bindgen-cli-$WBG_VERSION.crate"
  curl -sSfL -o "$crate" "https://static.crates.io/crates/wasm-bindgen-cli/wasm-bindgen-cli-$WBG_VERSION.crate"
  echo "$WBG_SHA256  $crate" | sha256sum -c -
  rm -rf "$WBG" && tar -xzf "$crate" -C "$WORK"
  (cd "$WBG" && cargo +"$TOOLCHAIN" vendor --locked --versioned-dirs "$WORK/wbg-vendor" >"$WORK/wbg-vendor.toml")
  echo "==> Building wasm-bindgen $WBG_VERSION (offline)"
  (cd "$WBG" && "${OFFLINE[@]}" cargo +"$TOOLCHAIN" build --offline --locked --release \
    --bin wasm-bindgen --config "$WORK/wbg-vendor.toml")
fi

echo "==> Building resvg-js for $TARGET (offline)"
RUSTFLAGS="--remap-path-prefix=$WORK/vendor=/vendor --remap-path-prefix=$ROOT=/resvg-js --remap-path-prefix=${CARGO_HOME:-$HOME/.cargo}=/cargo --remap-path-prefix=${RUSTUP_HOME:-$HOME/.rustup}=/rustup" \
  "${OFFLINE[@]}" cargo +"$TOOLCHAIN" build --offline --locked --release --lib \
  --target "$TARGET" --config "$WORK/vendor.toml"

echo "==> Generating bindings (offline)"
rm -rf "$WORK/out"
"${OFFLINE[@]}" "$WBG_BIN" --target web --out-name index --out-dir "$WORK/out" \
  "target/$TARGET/release/resvg_js.wasm"

cp "$WORK/out/index_bg.wasm" wasm/index_bg.wasm
if strings -n 8 wasm/index_bg.wasm | grep -qE "$HOME|/tmp/"; then
  echo "error: local paths leaked into wasm/index_bg.wasm" >&2
  exit 1
fi
sha256sum wasm/index_bg.wasm
