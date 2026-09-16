_nix_home_dir() {
  local config_dir

  if [[ -n "${HOME_MANAGER_CONFIG_DIR:-}" ]]; then
    config_dir="$HOME_MANAGER_CONFIG_DIR"
  elif [[ -n "${NIX_HOME_DIR:-}" ]]; then
    config_dir="$NIX_HOME_DIR"
  else
    config_dir="${XDG_CONFIG_HOME:-$HOME/.config}/nix-home"
  fi

  if [[ -d "$config_dir" ]]; then
    (cd -- "$config_dir" >/dev/null 2>&1 && pwd -P)
  else
    print -r -- "$config_dir"
  fi
}

_nix_home_require_flake() {
  local config_dir="$1"
  if [[ ! -f "$config_dir/flake.nix" ]]; then
    print -u2 -r -- "error: Home Manager flake not found: $config_dir/flake.nix"
    return 1
  fi
}

_nix_home_has_git_repo() {
  command git -C "$1" rev-parse --verify HEAD >/dev/null 2>&1
}

_nix_home_status() {
  local config_dir="$1"
  if _nix_home_has_git_repo "$config_dir"; then
    command git -C "$config_dir" status --short --branch
  fi
}

_nix_home_require_clean_if_git() {
  local config_dir="$1"
  local action="${2:-continue}"
  local git_status

  _nix_home_has_git_repo "$config_dir" || return 0
  git_status="$(command git -C "$config_dir" status --porcelain --untracked-files=normal)" || return
  if [[ -n "$git_status" ]]; then
    print -u2 -r -- "error: Home Manager configuration has uncommitted changes; refusing to $action"
    print -u2 -r -- "$git_status"
    return 1
  fi
}

_nix_home_exec_zsh() {
  local zsh_command
  zsh_command="$(command -v zsh)" || {
    print -u2 -r -- 'error: zsh is not available after switch'
    return 1
  }
  print -r -- '==> Restarting zsh'
  exec "$zsh_command"
}

_nix_home_switch() {
  local config_dir
  config_dir="$(_nix_home_dir)" || return
  _nix_home_require_flake "$config_dir" || return
  _nix_home_require_clean_if_git "$config_dir" switch || return
  _nix_home_status "$config_dir"

  if [[ ! -x "$config_dir/scripts/switch.sh" ]]; then
    print -u2 -r -- "error: Home Manager switch helper not found: $config_dir/scripts/switch.sh"
    return 1
  fi

  "$config_dir/scripts/switch.sh" "$@" || return
  _nix_home_exec_zsh
}

_nix_home_restore_lock() {
  local config_dir="$1"
  local start_head="$2"
  command git -C "$config_dir" reset --quiet "$start_head" -- flake.lock >/dev/null 2>&1 || true
  command git -C "$config_dir" restore --source="$start_head" --worktree -- flake.lock >/dev/null 2>&1 || true
}

_nix_home_update() {
  local config_dir start_head=""
  config_dir="$(_nix_home_dir)" || return
  _nix_home_require_flake "$config_dir" || return
  _nix_home_require_clean_if_git "$config_dir" update || return

  if _nix_home_has_git_repo "$config_dir"; then
    start_head="$(command git -C "$config_dir" rev-parse HEAD)" || return
  fi

  if ! nix flake update "$@" --flake "$config_dir"; then
    [[ -n "$start_head" ]] && _nix_home_restore_lock "$config_dir" "$start_head"
    return 1
  fi

  if [[ -n "$start_head" ]] && ! command git -C "$config_dir" diff --quiet -- flake.lock; then
    if ! command git -C "$config_dir" add -- flake.lock ||
      ! command git -C "$config_dir" commit -m 'chore: update flake inputs' -- flake.lock; then
      _nix_home_restore_lock "$config_dir" "$start_head"
      print -u2 -r -- 'error: commit failed; restored flake.lock'
      return 1
    fi
  fi

  _nix_home_switch
}

_nix_home_package_info() {
  local config_dir="$1"
  local package="$2"
  local expression
  expression='let
    configDir = builtins.getEnv "NIX_HOME_QUERY_DIR";
    packageAttr = builtins.getEnv "NIX_HOME_QUERY_PACKAGE";
    flake = builtins.getFlake ("path:" + configDir);
    lib = flake.inputs.nixpkgs.lib;
    pkgs = flake.inputs.nixpkgs.legacyPackages.${builtins.currentSystem};
    package = lib.attrByPath (lib.splitString "." packageAttr) null pkgs;
  in
    if package == null || !(lib.isDerivation package) then
      ""
    else
      package.outPath + "\n" + (lib.getName package)'

  NIX_HOME_DIR_QUERY_DIR="$config_dir" \
    NIX_HOME_DIR_QUERY_PACKAGE="$package" \
    nix --extra-experimental-features 'nix-command flakes' \
      --accept-flake-config eval --raw --impure --expr "$expression"
}

_nix_home_store_references_include() {
  local store_object="$1"
  local store_path="$2"
  local package_name="$3"
  local reference references

  references="$(nix-store -q --references "$store_object" 2>/dev/null)" || return 1
  for reference in "${(@f)references}"; do
    if [[ "$reference" == "$store_path" ||
      "${reference:t}" == *-"$package_name"-[0-9]* ||
      "${reference:t}" == *-"$package_name" ]]; then
      return 0
    fi
  done
  return 1
}

_nix_home_store_path_installed() {
  local store_path="$1"
  local package_name="$2"
  local profile package_set reference references
  local profiles=(
    "$HOME/.local/state/nix/profiles/home-manager"
    "$HOME/.nix-profile"
  )

  command -v nix-store >/dev/null 2>&1 || return 1
  for profile in "${profiles[@]}"; do
    [[ -e "$profile" || -L "$profile" ]] || continue
    if _nix_home_store_references_include "$profile" "$store_path" "$package_name"; then
      return 0
    fi

    references="$(nix-store -q --references "$profile" 2>/dev/null)" || continue
    for reference in "${(@f)references}"; do
      case "${reference:t}" in
        *-home-manager-path)
          package_set="$reference"
          if _nix_home_store_references_include "$package_set" "$store_path" "$package_name"; then
            return 0
          fi
          ;;
      esac
    done
  done
  return 1
}

_nix_home_validate_package() {
  local package="$1"
  if ! print -r -- "$package" | grep -Eq "^[A-Za-z_][A-Za-z0-9_'-]*(\.[A-Za-z_][A-Za-z0-9_'-]*)*$"; then
    print -u2 -r -- "error: invalid nixpkgs attribute: $package"
    return 1
  fi
}

_nix_home_packages_dir() {
  print -r -- "$1/modules/packages"
}

_nix_home_rollback_new_files() {
  local config_dir="$1"
  local start_head="$2"
  shift 2
  local module_file relative_path

  for module_file in "$@"; do
    relative_path="${module_file#$config_dir/}"
    if [[ -n "$start_head" ]]; then
      command git -C "$config_dir" reset --quiet "$start_head" -- "$relative_path" >/dev/null 2>&1 || true
    fi
    rm -f -- "$module_file"
  done
}

_nix_home_add_packages() {
  local -a packages=("$@")
  local -a module_files=()
  local -A seen=()
  local config_dir packages_dir package module_file package_info package_name package_out_path
  local start_head="" summary index

  (( ${#packages} > 0 )) || {
    print -u2 -r -- 'usage: nix-home add [pkg] NAME [NAME ...]'
    return 2
  }

  config_dir="$(_nix_home_dir)" || return
  _nix_home_require_flake "$config_dir" || return
  _nix_home_require_clean_if_git "$config_dir" 'add packages' || return
  packages_dir="$(_nix_home_packages_dir "$config_dir")" || return
  [[ -d "$packages_dir" ]] || {
    print -u2 -r -- "error: package module directory not found: $packages_dir"
    return 1
  }

  for package in "${packages[@]}"; do
    _nix_home_validate_package "$package" || return 2
    if [[ -n "${seen[$package]:-}" ]]; then
      print -u2 -r -- "error: duplicate package: $package"
      return 2
    fi
    seen[$package]=1
    module_file="$packages_dir/$package.nix"
    [[ ! -e "$module_file" ]] || {
      print -u2 -r -- "error: package module already exists: $module_file"
      return 1
    }
    module_files+=("$module_file")
  done

  for package in "${packages[@]}"; do
    package_info="$(_nix_home_package_info "$config_dir" "$package")" || {
      print -u2 -r -- "error: failed to query the pinned nixpkgs for: $package"
      return 1
    }
    [[ -n "$package_info" ]] || {
      print -u2 -r -- "error: package does not exist in the pinned nixpkgs: $package"
      return 1
    }
    package_out_path="${package_info%%$'\n'*}"
    package_name="${package_info#*$'\n'}"
    if _nix_home_store_path_installed "$package_out_path" "$package_name"; then
      print -u2 -r -- "error: package is already installed by Home Manager: $package"
      return 1
    fi
  done

  if _nix_home_has_git_repo "$config_dir"; then
    start_head="$(command git -C "$config_dir" rev-parse HEAD)" || return
  fi

  for (( index = 1; index <= ${#packages}; index++ )); do
    package="${packages[$index]}"
    module_file="${module_files[$index]}"
    if ! printf '%s\n' "{ pkgs, ... }:" '' "{ home.packages = [ pkgs.$package ]; }" > "$module_file"; then
      _nix_home_rollback_new_files "$config_dir" "$start_head" "${module_files[@]}"
      return 1
    fi
    print -r -- "Added $package in $module_file"
  done

  if [[ -n "$start_head" ]]; then
    local -a relative_paths=()
    for module_file in "${module_files[@]}"; do
      relative_paths+=("${module_file#$config_dir/}")
    done
    summary="${(j:, :)packages}"
    if ! command git -C "$config_dir" add -- "${relative_paths[@]}" ||
      ! command git -C "$config_dir" commit -m "feat(packages): add $summary" -- "${relative_paths[@]}"; then
      _nix_home_rollback_new_files "$config_dir" "$start_head" "${module_files[@]}"
      print -u2 -r -- 'error: commit failed; rolled back package modules'
      return 1
    fi
  fi

  _nix_home_switch
}

_nix_home_add() {
  if (( $# > 0 )) && [[ "$1" == cask ]]; then
    print -u2 -r -- 'error: cask management is outside nix-home'
    return 2
  fi
  if (( $# > 0 )) && [[ "$1" == pkg ]]; then
    shift
  fi
  _nix_home_add_packages "$@"
}

_nix_home_remove_packages() {
  local -a packages=("$@")
  local -a module_files=()
  local -A seen=()
  local config_dir packages_dir package module_file start_head="" summary

  (( ${#packages} > 0 )) || {
    print -u2 -r -- 'usage: nix-home rm [pkg] NAME [NAME ...]'
    return 2
  }

  config_dir="$(_nix_home_dir)" || return
  _nix_home_require_flake "$config_dir" || return
  _nix_home_require_clean_if_git "$config_dir" 'remove packages' || return
  packages_dir="$(_nix_home_packages_dir "$config_dir")" || return

  for package in "${packages[@]}"; do
    _nix_home_validate_package "$package" || return 2
    if [[ -n "${seen[$package]:-}" ]]; then
      print -u2 -r -- "error: duplicate package: $package"
      return 2
    fi
    seen[$package]=1
    module_file="$packages_dir/$package.nix"
    [[ -f "$module_file" ]] || {
      print -u2 -r -- "error: package is not managed: $package"
      return 1
    }
    module_files+=("$module_file")
  done

  if _nix_home_has_git_repo "$config_dir"; then
    start_head="$(command git -C "$config_dir" rev-parse HEAD)" || return
    for module_file in "${module_files[@]}"; do
      if ! command git -C "$config_dir" ls-files --error-unmatch -- "${module_file#$config_dir/}" >/dev/null 2>&1; then
        print -u2 -r -- "error: package module is not tracked by Git: $module_file"
        return 1
      fi
    done
  fi

  rm -f -- "${module_files[@]}" || return
  if [[ -n "$start_head" ]]; then
    local -a relative_paths=()
    for module_file in "${module_files[@]}"; do
      relative_paths+=("${module_file#$config_dir/}")
    done
    summary="${(j:, :)packages}"
    if ! command git -C "$config_dir" add -u -- "${relative_paths[@]}" ||
      ! command git -C "$config_dir" commit -m "chore(packages): remove $summary" -- "${relative_paths[@]}"; then
      command git -C "$config_dir" reset --quiet "$start_head" -- "${relative_paths[@]}" >/dev/null 2>&1 || true
      command git -C "$config_dir" restore --source="$start_head" --worktree -- "${relative_paths[@]}" >/dev/null 2>&1 || true
      print -u2 -r -- 'error: commit failed; restored package modules'
      return 1
    fi
  fi

  _nix_home_switch
}

_nix_home_remove() {
  if (( $# > 0 )) && [[ "$1" == cask ]]; then
    print -u2 -r -- 'error: cask management is outside nix-home'
    return 2
  fi
  if (( $# > 0 )) && [[ "$1" == pkg ]]; then
    shift
  fi
  _nix_home_remove_packages "$@"
}

_nix_home_search_packages() {
  local query="$1"
  local config_dir expression results
  config_dir="$(_nix_home_dir)" || return
  _nix_home_require_flake "$config_dir" || return
  expression='let
    configDir = builtins.getEnv "NIX_HOME_QUERY_DIR";
    query = builtins.getEnv "NIX_HOME_DIR_QUERY_NAME";
    flake = builtins.getFlake ("path:" + configDir);
    lib = flake.inputs.nixpkgs.lib;
    pkgs = flake.inputs.nixpkgs.legacyPackages.${builtins.currentSystem};
    candidates = lib.take 100 (builtins.filter
      (name: lib.hasInfix (lib.toLower query) (lib.toLower name))
      (builtins.attrNames pkgs));
    describePackage = name: package:
      let
        versionValue = package.version or "";
        descriptionValue = package.meta.description or "";
        version = if builtins.isString versionValue then versionValue else "";
        description = if builtins.isString descriptionValue then descriptionValue else "";
      in "${name}\t${version}\t${description}";
    describe = name:
      let attempted = builtins.tryEval pkgs.${name};
      in if !attempted.success || !(lib.isDerivation attempted.value) then null
      else describePackage name attempted.value;
    exactAttempt = builtins.tryEval (lib.attrByPath (lib.splitString "." query) null pkgs);
    exactResult = if exactAttempt.success && lib.isDerivation exactAttempt.value
      then describePackage query exactAttempt.value
      else null;
    fuzzyResults = builtins.filter (result: result != null) (map describe candidates);
    results = if lib.hasInfix "." query && exactResult != null
      then [ exactResult ]
      else fuzzyResults;
  in
    lib.concatStringsSep "\n" results'

  results="$(NIX_HOME_QUERY_DIR="$config_dir" \
    NIX_HOME_DIR_HOME_QUERY_NAME="$query" \
    nix --extra-experimental-features 'nix-command flakes' \
      --accept-flake-config eval --raw --impure --expr "$expression")" || return
  [[ -n "$results" ]] || {
    print -u2 -r -- "No package matches: $query"
    return 1
  }
  print -r -- "$results"
}

_nix_home_search() {
  if (( $# > 0 )) && [[ "$1" == cask ]]; then
    print -u2 -r -- 'error: cask search is outside nix-home'
    return 2
  fi
  if (( $# == 2 )) && [[ "$1" == pkg ]]; then
    shift
  fi
  if (( $# != 1 )); then
    print -u2 -r -- 'usage: nix-home search [pkg] NAME'
    return 2
  fi
  _nix_home_search_packages "$1"
}

_nix_home_print_columns() {
  local -a items=("$@")
  (( ${#items} > 0 )) || return 0
  local terminal_width="${COLUMNS:-}"
  if [[ ! "$terminal_width" == <-> || "$terminal_width" -le 0 ]]; then
    terminal_width="$(tput cols 2>/dev/null)" || terminal_width=80
  fi
  local item max_width=0 column_width column_count row_count row column index
  for item in "${items[@]}"; do
    (( ${#item} > max_width )) && max_width=${#item}
  done
  column_width=$(( max_width + 2 ))
  column_count=$(( terminal_width / column_width ))
  (( column_count < 1 )) && column_count=1
  (( column_count > ${#items} )) && column_count=${#items}
  row_count=$(( (${#items} + column_count - 1) / column_count ))
  local -a row_items=()
  for (( row = 1; row <= row_count; row++ )); do
    row_items=()
    for (( column = 0; column < column_count; column++ )); do
      index=$(( row + column * row_count ))
      (( index <= ${#items} )) && row_items+=("${items[$index]}")
    done
    for (( column = 1; column <= ${#row_items}; column++ )); do
      if (( column < ${#row_items} )); then
        printf '%-*s' "$column_width" "${row_items[$column]}"
      else
        printf '%s\n' "${row_items[$column]}"
      fi
    done
  done
}

_nix_home_list_packages() {
  local config_dir packages_dir module_file package
  local -a packages=()
  config_dir="$(_nix_home_dir)" || return
  _nix_home_require_flake "$config_dir" || return
  packages_dir="$(_nix_home_packages_dir "$config_dir")" || return
  for module_file in "$packages_dir"/*.nix(N); do
    [[ "${module_file:t}" == default.nix ]] && continue
    package="${module_file:t}"
    packages+=("${package%.nix}")
  done
  _nix_home_print_columns "${packages[@]}"
}

_nix_home_list() {
  if (( $# > 0 )) && [[ "$1" == cask ]]; then
    print -u2 -r -- 'error: cask listing is outside nix-home'
    return 2
  fi
  if (( $# == 1 )) && [[ "$1" == pkg ]]; then
    shift
  fi
  if (( $# != 0 )); then
    print -u2 -r -- 'usage: nix-home list [pkg]'
    return 2
  fi
  _nix_home_list_packages
}

_nix_home_clean() {
  if (( $# > 1 )); then
    print -u2 -r -- 'usage: nix-home clean [RETENTION_PERIOD]'
    return 2
  fi
  local retention_period="${1:-}"
  if [[ -n "$retention_period" ]] &&
    ! print -r -- "$retention_period" | grep -Eq '^[1-9][0-9]*d$'; then
    print -u2 -r -- "error: invalid retention period: $retention_period (expected e.g. 30d)"
    return 2
  fi
  local collector
  collector="$(command -v nix-collect-garbage)" || {
    print -u2 -r -- 'error: nix-collect-garbage is not available'
    return 1
  }
  if [[ -n "$retention_period" ]]; then
    "$collector" --delete-older-than "$retention_period"
  else
    "$collector" -d
  fi
}

_nix_home_usage() {
  cat <<'USAGE'
Usage: nix-home COMMAND [ARGUMENTS]

Commands:
  switch [ARGUMENTS]  Apply standalone Home Manager
  update [INPUTS]     Update Home Manager flake inputs, then switch
  add [pkg] NAMES     Add packages, optionally commit, then switch
  rm [pkg] NAMES      Remove packages, optionally commit, then switch
  remove [pkg] NAMES  Alias for rm
  search [pkg] NAME   Search the pinned nixpkgs
  list [pkg]          List Home Manager packages
  clean [PERIOD]      Delete old user generations
USAGE
}

nix-home() {
  local subcommand="${1:-}"
  case "$subcommand" in
    switch) shift; _nix_home_switch "$@" ;;
    update) shift; _nix_home_update "$@" ;;
    add) shift; _nix_home_add "$@" ;;
    rm|remove) shift; _nix_home_remove "$@" ;;
    search) shift; _nix_home_search "$@" ;;
    list) shift; _nix_home_list "$@" ;;
    clean) shift; _nix_home_clean "$@" ;;
    -h|--help|'') _nix_home_usage ;;
    *)
      _nix_home_usage >&2
      print -u2 -r -- "error: unknown command: $subcommand"
      return 2
      ;;
  esac
}
