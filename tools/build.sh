#!/usr/bin/env bash
# Builds kambr-site into public/ from src/ and the Kambr documentation, or
# with "check", confirms public/ matches a fresh build and passes the search
# and link checks. KAMBR_DIR is the compiler checkout whose docs are published
# (default ../kambr), KAMBR_BRANCH the branch GitHub links point at (default
# main), and TREE_SITTER_KAMBR_DIR the grammar checkout
# (default ../tree-sitter-kambr).
set -euo pipefail

site_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export KAMBR_SITE_DIR="${site_root}"
if test "${KAMBR_SITE_SHELL:-}" != 1; then
  exec nix develop "${site_root}" --command env KAMBR_SITE_SHELL=1 bash "$0" "$@"
fi
export KAMBR_DIR="${KAMBR_DIR:-${site_root}/../kambr}"
export KAMBR_BRANCH="${KAMBR_BRANCH:-main}"
tree_sitter_kambr="${TREE_SITTER_KAMBR_DIR:-${site_root}/../tree-sitter-kambr}"
export PLAYGROUND_ASSETS="${site_root}/.build/playground"
mode="${1:-build}"

rm -rf "${PLAYGROUND_ASSETS}"
mkdir -p "${PLAYGROUND_ASSETS}/scripts"

(cd "${KAMBR_DIR}" && nix develop --command dune build -j "${KAMBR_BUILD_JOBS:-1}" --profile release src/browser/playground.bc.js)
cp "${KAMBR_DIR}/_build/default/src/browser/playground.bc.js" \
  "${PLAYGROUND_ASSETS}/scripts/kambr-compiler.js"

npm ci --ignore-scripts \
  --prefix "${site_root}/tools/playground"
npm run build \
  --prefix "${site_root}/tools/playground"
cp "${site_root}/tools/playground/dist/playground.js" \
  "${PLAYGROUND_ASSETS}/scripts/playground.js"
cp "${site_root}/tools/playground/dist/playground-worker.js" \
  "${PLAYGROUND_ASSETS}/scripts/playground-worker.js"
cp "${site_root}/tools/playground/node_modules/web-tree-sitter/tree-sitter.wasm" \
  "${PLAYGROUND_ASSETS}/scripts/tree-sitter.wasm"

tree-sitter build --wasm -o "${PLAYGROUND_ASSETS}/scripts/tree-sitter-kambr.wasm" \
  "${tree_sitter_kambr}"
cp "${tree_sitter_kambr}/queries/highlights.scm" \
  "${PLAYGROUND_ASSETS}/scripts/kambr-highlights.scm"

cargo run --quiet --release --manifest-path "${site_root}/tools/site/Cargo.toml" -- "${mode}"
