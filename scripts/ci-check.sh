#!/usr/bin/env bash
set -euo pipefail

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

info() {
  printf '==> %s\n' "$*"
}

usage() {
  cat <<'USAGE'
Usage: scripts/ci-check.sh COMMAND

Commands:
  eval         Check shell/Nix syntax and evaluate all supported configurations.
  pre-commit   Reject tracked unstaged changes, check the index, then run eval.
  build-local  Build the machine-local Home Manager activation package without activating it.
USAGE
}

repo_root() {
  git rev-parse --show-toplevel 2>/dev/null || {
    cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." >/dev/null 2>&1
    pwd -P
  }
}

tracked_or_found_files() {
  local pattern="$1"

  if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    git ls-files "$pattern"
    git ls-files --others --exclude-standard "$pattern"
  else
    find . -type f -name "$pattern" \
      ! -path './.git/*' \
      ! -path './result/*' \
      ! -path './result-*/*'
  fi
}

require_command() {
  command -v "$1" >/dev/null 2>&1 || die "$1 is required"
}

check_shell_syntax() {
  local file

  info 'Checking Bash syntax'
  while IFS= read -r file; do
    [ -f "$file" ] || continue
    bash -n "$file"
  done < <(tracked_or_found_files '*.sh')

  info 'Checking Zsh syntax'
  while IFS= read -r file; do
    [ -f "$file" ] || continue
    zsh -n "$file"
  done < <(tracked_or_found_files '*.zsh')
}

check_nix_syntax() {
  local file

  info 'Checking Nix syntax'
  while IFS= read -r file; do
    [ -f "$file" ] || continue
    nix-instantiate --parse "$file" >/dev/null
  done < <(tracked_or_found_files '*.nix')
}

check_flake() {
  info 'Checking flake outputs'
  nix "${NIX_FLAGS[@]}" flake check "$FLAKE_REF"
}

eval_configuration() {
  local name="$1"

  info "Evaluating Home Manager configuration: $name"
  nix "${NIX_FLAGS[@]}" eval --raw \
    "$FLAKE_REF#homeConfigurations.$name.activationPackage.drvPath" >/dev/null
}

run_eval() {
  require_command nix
  require_command nix-instantiate
  require_command zsh

  check_shell_syntax
  check_nix_syntax
  check_flake
  eval_configuration default
  eval_configuration ci-aarch64-darwin
  eval_configuration ci-aarch64-linux
  eval_configuration ci-x86_64-linux
}

check_untracked_local_files() {
  local tracked_local_files

  tracked_local_files="$(git ls-files -- \
    '.env' '.env.*' \
    'local.nix' 'local-*.nix' \
    'AGENTS.md' 'MEMORY.md' \
    'result' 'result-*')"
  [ -z "$tracked_local_files" ] || die "machine-local files are tracked: $tracked_local_files"
}

run_pre_commit() {
  git rev-parse --is-inside-work-tree >/dev/null 2>&1 || die 'pre-commit requires a Git worktree'
  git diff --quiet || die 'tracked unstaged changes exist; stage or revert them before committing'
  git diff --check
  git diff --cached --check
  check_untracked_local_files
  run_eval
}

build_local() {
  [ -f "$REPO_ROOT/local.nix" ] || die "machine-local configuration is missing: $REPO_ROOT/local.nix"
  require_command nix

  info 'Building the machine-local Home Manager activation package'
  nix "${NIX_FLAGS[@]}" build --no-link \
    "$FLAKE_REF#homeConfigurations.default.activationPackage"
}

main() {
  local command="${1:-}"

  if [ -z "$command" ] || [ "$command" = -h ] || [ "$command" = --help ]; then
    usage
    exit 0
  fi

  REPO_ROOT="$(repo_root)"
  cd -- "$REPO_ROOT"
  FLAKE_REF="path:$REPO_ROOT"
  NIX_FLAGS=(--extra-experimental-features 'nix-command flakes' --accept-flake-config)

  case "$command" in
    eval) run_eval ;;
    pre-commit) run_pre_commit ;;
    build-local) build_local ;;
    *)
      usage >&2
      die "unknown command: $command"
      ;;
  esac
}

main "$@"
