{ ... }:

{
  imports = [
    ./modules/packages.nix
    ./modules/shell.nix
    ./modules/git.nix
    ./modules/xdg-configs.nix
  ];

  home.username = "mio";
  home.homeDirectory = "/Users/mio";

  # Keep this at the version used by the existing ~/.config/home-manager/home.nix.
  home.stateVersion = "26.05";

  nixpkgs.config.allowUnfree = true;
  programs.home-manager.enable = true;
}
