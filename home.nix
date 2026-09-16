{ ... }:

{
  imports = [
    ./modules/packages
    ./modules/policies
  ];

  xdg = {
    enable = true;

    configFile."nix/nix.conf".text = ''
      extra-experimental-features = nix-command flakes
      accept-flake-config = true
    '';
  };

  home = {
    sessionVariables = {
      EDITOR = "nvim";
      VISUAL = "nvim";
    };

    sessionPath = [ ];
    stateVersion = "26.05";
  };

  programs.home-manager.enable = true;
}
