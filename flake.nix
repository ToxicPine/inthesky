{
  description = "inthesky — container image infrastructure for NixOS + Home Manager on Fly.io";

  inputs = { };

  outputs =
    { self, ... }:
    {
      lib.mkFlake =
        {
          pkgs,
          home-manager,
          system,
          userPartitionMount,
          systemConfig,
          sharedHomeConfig,
          userConfig,
          extraArgs ? { },
          flakeRoot ? null,
          flakeInclude ? [ "*.nix" "*.sh" "flake.lock" ],
          flakeExclude ? [ ],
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

          # Recursively collect files from flakeRoot matching include globs
          matchesGlob = pattern: name:
            let
              # Simple glob: "*.ext" matches any file ending in .ext
              ext = builtins.substring 2 (builtins.stringLength pattern) pattern;
              isWildcard = builtins.substring 0 2 pattern == "*.";
            in
            if isWildcard then
              let
                nameLen = builtins.stringLength name;
                extLen = builtins.stringLength ext;
              in
              nameLen >= extLen + 1
              && builtins.substring (nameLen - extLen) extLen name == ext
            else
              name == pattern;

          matchesAny = patterns: name:
            builtins.any (p: matchesGlob p name) patterns;

          collectFlakeFiles = dir: prefix:
            let
              entries = builtins.readDir dir;
              names = builtins.attrNames entries;
            in
            builtins.concatMap (name:
              let
                type = entries.${name};
                relPath = if prefix == "" then name else "${prefix}/${name}";
              in
              if type == "directory" then
                collectFlakeFiles (dir + "/${name}") relPath
              else if (matchesAny flakeInclude name) && !(matchesAny flakeExclude name) then
                [{ name = relPath; path = dir + "/${name}"; }]
              else
                []
            ) names;

          flakeConfigSources =
            if flakeRoot != null then
              collectFlakeFiles flakeRoot ""
            else
              [];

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

          sysConfig = systemConfig (extraArgs // { inherit pkgs mkScript; });

          resolveCommand =
            {
              name,
              command,
              args ? [ ],
              ...
            }:
            let
              drv = if builtins.isPath command then import command { inherit pkgs; } else command;
              program =
                if drv ? meta && drv.meta ? mainProgram && drv.meta.mainProgram != null then
                  drv.meta.mainProgram
                else if drv ? pname then
                  drv.pname
                else
                  name;
            in
            [ "${drv}/bin/${program}" ] ++ args;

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
              extraSpecialArgs = extraArgs;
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
            inherit pkgs userPartitionMount;
            users = loadedUsers;
            imageName = sysConfig.imageName;
            system = resolvedSystem;
            ociConfig = mergedOciConfig;
            homeActivationPackages = builtins.mapAttrs (_: hc: hc.activationPackage) homeConfigurations;
            entrypoint = pkgs.writeShellScript "entrypoint" (builtins.readFile ./lib/entrypoint.sh);
            configSources = flakeConfigSources;
          };
        in
        {
          packages.${system}.default = image;
          lib = { inherit mkHome mkScript; };
          inherit homeConfigurations;
        };
    };
}
