#!/usr/bin/env bash
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
nix_bin="${NIX_BIN:-/nix/var/nix/profiles/default/bin/nix}"

if [[ ! -x "$nix_bin" ]]; then
  echo "nix not found at $nix_bin" >&2
  exit 1
fi

cd "$repo_dir"
exec "$nix_bin" --extra-experimental-features "nix-command flakes" flake check --no-write-lock-file
