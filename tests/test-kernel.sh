#!/usr/bin/env bash
set -euo pipefail
ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
npm install --prefix "$TMP" --ignore-scripts --no-audit --no-fund \
  @ai-ecoverse/slicc-kernel@1.204.0 \
  @ai-ecoverse/wasm-bash@5.3.0-23 \
  @ai-ecoverse/wasm-coreutils@9.12.0-18 \
  @ai-ecoverse/wasm-curl@8.22.0-10 \
  @ai-ecoverse/wasm-jq@1.8.2-6 \
  @ai-ecoverse/wasm-sed@4.10.0-7 \
  @ai-ecoverse/wasm-gawk@5.4.1-7 \
  @ai-ecoverse/wasm-grep@3.12.0-8 \
  @ai-ecoverse/wasm-findutils@4.11.0-5 \
  @ai-ecoverse/wasm-tar@1.35.0-9 \
  @ai-ecoverse/wasm-gzip@1.15.0-6 \
  @ai-ecoverse/wasm-tls-engine@4.3.0-2
KERNEL_NODE_MODULES="$TMP/node_modules" node "$ROOT_DIR/tests/test-kernel.mjs"
