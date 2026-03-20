{
  description = "inthesky — container image infrastructure for NixOS + Home Manager on Fly.io";

  inputs = {
    nix2container.url = "github:nlewo/nix2container";
  };

  outputs =
    { self, nix2container, ... }:
    {
      lib.mkFlake =
        {
          pkgs,
          pkgs-unstable ? pkgs,
          home-manager,
          system,
          userPartitionMount,
          systemConfig,
          sharedHomeConfig,
          userConfig,
        }:
        let
          mkScript =
            arg:
            let
              attrs = if builtins.isPath arg then { script = arg; } else arg;
              name = builtins.replaceStrings [ ".sh" ] [ "" ] (
                builtins.baseNameOf (toString attrs.script)
              );
            in
            pkgs.writeShellApplication {
              inherit name;
              runtimeInputs = attrs.deps or [ ];
              text = builtins.readFile attrs.script;
            };

          # Load user config: path to directory (per-file) or attrset
          loadedUsers =
            if builtins.isPath userConfig then
              let
                entries = builtins.readDir userConfig;
                nixFiles = builtins.filter (name: builtins.match ".*\\.nix" name != null) (
                  builtins.attrNames entries
                );
              in
              builtins.listToAttrs (
                map (filename: {
                  name = builtins.replaceStrings [ ".nix" ] [ "" ] filename;
                  value = import (userConfig + "/${filename}");
                }) nixFiles
              )
            else
              userConfig;

          sysConfig = systemConfig { inherit pkgs pkgs-unstable mkScript; };

          resolveCommand =
            {
              name,
              command,
              args ? [ ],
              ...
            }:
            let
              drv = if builtins.isPath command then import command { inherit pkgs; } else command;
            in
            [ "${drv}/bin/${name}" ] ++ args;

          resolveDaemons =
            daemons:
            builtins.map (
              daemon:
              (builtins.removeAttrs daemon [ "args" ])
              // {
                command = resolveCommand daemon;
              }
            ) daemons;

          mkHome =
            username:
            home-manager.lib.homeManagerConfiguration {
              inherit pkgs;
              extraSpecialArgs = { inherit pkgs-unstable; };
              modules =
                (if builtins.isList sharedHomeConfig then sharedHomeConfig else [ sharedHomeConfig ])
                ++ [
                  {
                    home.username = username;
                    home.homeDirectory = "/home/${username}";
                  }
                ]
                ++ (
                  if loadedUsers.${username} ? home then [ loadedUsers.${username}.home ] else [ ]
                );
            };

          homeConfigurations = builtins.mapAttrs (name: _: mkHome name) loadedUsers;

          # Merge user-provided OCI config with inthesky defaults
          userOciConfig = sysConfig.config or { };
          defaultOciConfig = {
            Env = [
              "PATH=/bin:/sbin:/usr/bin:/usr/sbin"
              "NIX_PAGER=cat"
              "NIX_PATH=nixpkgs=flake:nixpkgs"
              "HOME=/root"
            ];
            Volumes = {
              "${userPartitionMount}" = { };
            };
          };
          mergedOciConfig =
            defaultOciConfig
            // (builtins.removeAttrs userOciConfig [ "Env" "Volumes" ])
            // {
              Env = defaultOciConfig.Env ++ (userOciConfig.Env or [ ]);
              Volumes = defaultOciConfig.Volumes // (userOciConfig.Volumes or { });
            };

          resolvedSystem = sysConfig // {
            daemons = resolveDaemons sysConfig.daemons;
            entrypoint = (builtins.removeAttrs sysConfig.entrypoint [ "args" ]) // {
              command = resolveCommand sysConfig.entrypoint;
            };
          };

          image = import ./lib/image.nix {
            inherit pkgs nix2container userPartitionMount;
            users = loadedUsers;
            imageName = sysConfig.imageName;
            system = resolvedSystem;
            ociConfig = mergedOciConfig;
            homeActivationPackages = builtins.mapAttrs (_: hc: hc.activationPackage) homeConfigurations;
            entrypoint = pkgs.writeShellScript "entrypoint" (builtins.readFile ./lib/entrypoint.sh);
            configSources = [
              {
                name = "lib/image.nix";
                path = ./lib/image.nix;
              }
              {
                name = "lib/entrypoint.sh";
                path = ./lib/entrypoint.sh;
              }
            ];
          };
        in
        {
          packages.${system}.default = image;
          lib = { inherit mkHome mkScript; };
          inherit homeConfigurations;
        };
    };
}
