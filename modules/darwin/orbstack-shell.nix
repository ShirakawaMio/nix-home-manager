{ lib, ... }:

{
  programs.zsh.profileExtra = lib.mkAfter ''
    source "$HOME/.orbstack/shell/init.zsh" 2>/dev/null || true
  '';
}
