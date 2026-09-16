#!/usr/bin/env bash
set -euo pipefail

config_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." >/dev/null 2>&1 && pwd -P)"

if [ ! -f "$config_dir/local.nix" ]; then
  printf 'error: machine-local configuration is missing: %s/local.nix\n' "$config_dir" >&2
  printf 'Copy local.example.nix to local.nix and set this machine configuration.\n' >&2
  exit 1
fi

nix_config="extra-experimental-features = nix-command flakes"

case "${NIX_CONFIG:-}" in
  *accept-flake-config*)
    ;;
  *)
    nix_config="$nix_config
accept-flake-config = true"
    ;;
esac

if [ -n "${NIX_CONFIG:-}" ]; then
  export NIX_CONFIG="$NIX_CONFIG
$nix_config"
else
  export NIX_CONFIG="$nix_config"
fi

nix --extra-experimental-features "nix-command flakes" \
  --accept-flake-config build \
  "path:$config_dir#homeConfigurations.default.activationPackage" \
  -o "$config_dir/result-home" "$@"

exec env HOME_MANAGER_BACKUP_EXT="${HOME_MANAGER_BACKUP_EXT:-hm-backup}" \
  "$config_dir/result-home/activate"
