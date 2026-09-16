{ config, ... }:

{
  programs.git = {
    enable = true;

    settings = {
      user = {
        name = "ShirakawaMio";
        email = "abcgfsmile@gmail.com";
      };

      core = {
        editor = "nvim";
        excludesFile = "${config.xdg.configHome}/git/ignore";
      };
      init.defaultBranch = "main";
    };
  };

  xdg.configFile."git/ignore".source = ../../files/git/ignore;
}
