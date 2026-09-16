{
  description = ''Mio Home Manager configuration'';

  nixConfig.extra-experimental-features = [
    ''nix-command''
    ''flakes''
  ];

  inputs = {
    nixpkgs.url = ''github:NixOS/nixpkgs/nixpkgs-unstable'';

    home-manager = {
      url = ''github:nix-community/home-manager'';
      inputs.nixpkgs.follows = ''nixpkgs'';
    };

    lazyvim = {
      url = ''github:pfassina/lazyvim-nix'';
      inputs.nixpkgs.follows = ''nixpkgs'';
    };
  };

  outputs = inputs@{ nixpkgs, home-manager, ... }:
  let
    lib = nixpkgs.lib;
    supportedSystems = [
      ''aarch64-darwin''
      ''aarch64-linux''
      ''x86_64-linux''
    ];
    reservedConfigurationNames = [
      ''default''
      ''ci-aarch64-darwin''
      ''ci-aarch64-linux''
      ''ci-x86_64-linux''
    ];
    requiredLocalKeys = [
      ''username''
      ''homeDirectory''
      ''system''
      ''configurationName''
      ''configDirectory''
    ];

    localConfigFile = ./local.nix;
    rawLocalConfig =
      if builtins.pathExists localConfigFile then
        import localConfigFile
      else
        import ./local.example.nix;

    validateLocalConfig = config:
      if !builtins.isAttrs config then
        throw ''local configuration must be an attribute set''
      else
        let
          missingKeys = lib.filter
            (name: !builtins.hasAttr name config)
            requiredLocalKeys;
          unknownKeys = lib.filter
            (name: !builtins.elem name requiredLocalKeys)
            (builtins.attrNames config);
          nonStringKeys = lib.filter
            (name: builtins.hasAttr name config && !builtins.isString config.${name})
            requiredLocalKeys;
        in
        if missingKeys != [] then
          throw ''local configuration is missing: ${lib.concatStringsSep ", " missingKeys}''
        else if unknownKeys != [] then
          throw ''local configuration has unknown keys: ${lib.concatStringsSep ", " unknownKeys}''
        else if nonStringKeys != [] then
          throw ''local configuration values must be strings: ${lib.concatStringsSep ", " nonStringKeys}''
        else if !builtins.elem config.system supportedSystems then
          throw ''unsupported Home Manager system: ${config.system}''
        else if !lib.hasPrefix ''/'' config.homeDirectory then
          throw ''homeDirectory must be an absolute path''
        else if !lib.hasPrefix ''/'' config.configDirectory then
          throw ''configDirectory must be an absolute path''
        else if config.username == '''' || config.configurationName == '''' then
          throw ''username and configurationName must not be empty''
        else if builtins.elem config.configurationName reservedConfigurationNames then
          throw ''configurationName is reserved: ${config.configurationName}''
        else
          config;

    localConfig = validateLocalConfig rawLocalConfig;

    mkPkgs = system:
      import nixpkgs {
        inherit system;
        config.allowUnfree = true;
      };

    mkHomeConfiguration = config:
      home-manager.lib.homeManagerConfiguration {
        pkgs = mkPkgs config.system;
        extraSpecialArgs = {
          inherit inputs;
        };

        modules = [
          ./home.nix
          {
            home = {
              username = config.username;
              homeDirectory = config.homeDirectory;
              sessionVariables.HOME_MANAGER_CONFIG_DIR = config.configDirectory;
            };
          }
        ] ++ lib.optionals (lib.hasSuffix ''-darwin'' config.system) [
          ./modules/darwin
        ];
      };

    localHomeConfiguration = mkHomeConfiguration localConfig;
    mkCiConfiguration = system:
      let
        isDarwin = lib.hasSuffix ''-darwin'' system;
        homeDirectory = if isDarwin then ''/Users/runner'' else ''/home/runner'';
      in
      mkHomeConfiguration {
        username = ''runner'';
        inherit homeDirectory system;
        configurationName = ''ci-${system}'';
        configDirectory = ''${homeDirectory}/.config/nix-home'';
      };
  in {
    homeConfigurations = {
      default = localHomeConfiguration;
      ${localConfig.configurationName} = localHomeConfiguration;
      ci-aarch64-darwin = mkCiConfiguration ''aarch64-darwin'';
      ci-aarch64-linux = mkCiConfiguration ''aarch64-linux'';
      ci-x86_64-linux = mkCiConfiguration ''x86_64-linux'';
    };
  };
}
