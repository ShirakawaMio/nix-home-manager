{ inputs, pkgs, ... }:

{
  imports = [
    inputs.lazyvim.homeManagerModules.default
  ];

  programs.lazyvim = {
    enable = true;

    configFiles = ../../files/lazyvim;

    extras = {
      ai = {
        copilot.enable = true;
        "copilot-chat".enable = true;
      };

      coding = {
        luasnip.enable = true;
        "nvim-cmp".enable = true;
        yanky.enable = true;
      };

      dap = {
        core.enable = true;
        nlua.enable = true;
      };

      editor = {
        dial.enable = true;
        "inc-rename".enable = true;
      };

      lang = {
        json.enable = true;
        markdown.enable = true;
        rust.enable = true;
        tex.enable = true;
        toml.enable = true;
        yaml.enable = true;
      };

      test.core.enable = true;
    };

    # Copilot requires Node.js; curl was part of the previous Neovim environment.
    extraPackages = with pkgs; [
      nodejs_22
      curl
    ];
  };

  xdg.configFile = {
    "nvim/.neoconf.json".source = ../../files/lazyvim/neoconf.json;
    "nvim/stylua.toml".source = ../../files/lazyvim/stylua.toml;
  };
}
