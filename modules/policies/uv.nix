{ config, pkgs, lib, ... }:

let
  blockedDir = "${config.xdg.stateHome}/global-install-blocked";
  realUv = "${pkgs.uv}/bin/uv";

  uvBlocker = pkgs.writeShellScriptBin "uv" ''
    if [ "$1" = "tool" ]; then
      case "$2" in
        install|upgrade|update-shell)
          echo "Blocked: uv global tool management is disabled."
          echo "Use uvx or uv add --dev instead."
          exit 1
          ;;
      esac
    fi

    exec ${realUv} "$@"
  '';
in
{
  home.packages = [
    (lib.hiPrio uvBlocker)
  ];

  home.sessionVariables = {
    UV_TOOL_DIR = "${blockedDir}/uv/tools";
    UV_TOOL_BIN_DIR = "${blockedDir}/uv/bin";
  };

  home.activation.blockGlobalUvInstallDir =
    lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      mkdir -p "${blockedDir}"
      chmod 500 "${blockedDir}"
    '';
}
