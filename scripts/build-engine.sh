#!/bin/bash
# Builds the Rust engine as a static library.
set -euo pipefail
cd "$(dirname "$0")/../engine"

# rustup toolchains can exist without the `cargo` proxy being on PATH.
if ! command -v cargo >/dev/null; then
    for bin in "$HOME/.cargo/bin" "$HOME"/.rustup/toolchains/stable-*/bin; do
        if [ -x "$bin/cargo" ]; then PATH="$bin:$PATH"; break; fi
    done
fi
command -v cargo >/dev/null || { echo "Rust is required: https://rustup.rs" >&2; exit 1; }

MACOSX_DEPLOYMENT_TARGET=14.0 cargo build --release --locked
