{ config, pkgs, lib, ... }:

let
  blockedDir = "${config.xdg.stateHome}/global-install-blocked";
  realBun = "${pkgs.bun}/bin/bun";

  bunBlocker = pkgs.writeShellScriptBin "bun" ''
    if [ "$1" = "install" ] || [ "$1" = "add" ]; then
      for arg in "$@"; do
        case "$arg" in
          -g|--global)
            echo 'Blocked: global bun install is disabled.'
            echo 'Use project dependencies or bunx instead.'
            exit 1
            ;;
        esac
      done
    fi

    if [ "$1" = "pm" ] && [ "$2" = "trust" ]; then
      for arg in "$@"; do
        case "$arg" in
          -g|--global)
            echo 'Blocked: global bun trust is disabled.'
            exit 1
            ;;
        esac
      done
    fi

    exec ${realBun} "$@"
  '';
in
{
  home.packages = [
    (lib.hiPrio bunBlocker)
  ];

  home.sessionVariables.BUN_INSTALL = "${blockedDir}/bun";

  home.activation.blockGlobalBunInstallDir =
    lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      mkdir -p "${blockedDir}"
      chmod 500 "${blockedDir}"
    '';
}
