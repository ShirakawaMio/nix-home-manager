{ config, lib, ... }:

{
  programs.zsh = {
    dotDir = config.home.homeDirectory;

    enable = true;
    enableCompletion = true;
    autosuggestion.enable = true;
    syntaxHighlighting.enable = true;

    oh-my-zsh = {
      enable = true;
      theme = "robbyrussell";
      plugins = [
        "git"
      ];
    };

    shellAliases = {
      zshconfig = "$EDITOR ~/.zshrc";
      ll = "ls -lah";
    };

    initContent = ''
      zstyle ':completion:*' matcher-list \
        'm:{a-z0-9}={A-Z0-9}' \
        'r:|[._-]=* r:|=*' \
        'l:|=* r:|=*'
    '' + builtins.readFile ../../files/zsh/nix-darwin-commands.zsh
    + lib.optionalString config.programs.git.enable ''

      git() {
        local subcommand="$1"

        command git "$@"
        local exit_code=$?

        case "$subcommand" in
          add|rm|mv|checkout|switch|restore|reset|merge|rebase|\
          cherry-pick|revert|pull|clean)
            command git status --short --branch
            ;;
          stash)
            case "$2" in
              apply|push|save|drop|clear)
                command git status --short --branch
                ;;
            esac
            ;;
        esac

        return "$exit_code"
      }
    '';
  };
}
