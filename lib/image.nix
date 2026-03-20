{
  pkgs,
  nix2container,
  users,
  system,
  ociConfig,
  homeActivationPackages,
  configSources,
  entrypoint,
  imageName,
  userPartitionMount,
}:

let
  n2c = nix2container.packages.${pkgs.system}.nix2container;

  nixbldCount = 10;

  userList = builtins.attrValues (
    builtins.mapAttrs (name: cfg: {
      inherit name;
      inherit (cfg) uid;
    }) users
  );

  passwdFile = pkgs.writeText "passwd" (
    "root:x:0:0:root:/root:/bin/bash\n"
    + "nobody:x:65534:65534:nobody:/nonexistent:/bin/false\n"
    + builtins.concatStringsSep "\n" (
      map (
        i:
        "nixbld${toString i}:x:${toString (30000 + i)}:30000:Nix build user ${toString i}:/var/empty:/bin/false"
      ) (builtins.genList (i: i + 1) nixbldCount)
    )
    + "\n"
    + builtins.concatStringsSep "\n" (
      map (u: "${u.name}:x:${toString u.uid}:${toString u.uid}::/home/${u.name}:/bin/bash") userList
    )
    + "\n"
  );

  groupFile = pkgs.writeText "group" (
    "root:x:0:\n"
    + "nixbld:x:30000:"
    + builtins.concatStringsSep "," (
      map (i: "nixbld${toString i}") (builtins.genList (i: i + 1) nixbldCount)
    )
    + "\n"
    + "nobody:x:65534:\n"
    + builtins.concatStringsSep "\n" (map (u: "${u.name}:x:${toString u.uid}:") userList)
    + "\n"
  );

  usersJson = pkgs.writeText "users.json" (builtins.toJSON userList);

  activationsJson = pkgs.writeText "activations.json" (
    builtins.toJSON (builtins.mapAttrs (_: pkg: "${pkg}") homeActivationPackages)
  );

  entrypointJson = pkgs.writeText "entrypoint.json" (builtins.toJSON (system.entrypoint // {
    userRebuild = system.userRebuild or true;
    inherit userPartitionMount;
  }));

  daemonsJson = pkgs.writeText "daemons.json" (builtins.toJSON system.daemons);

  # All config/metadata files assembled into a single derivation
  configTree = pkgs.runCommand "inthesky-config" { } ''
    mkdir -p $out/etc/nixcfg/lib $out/etc/nix
    mkdir -p $out/usr/bin
    mkdir -p $out/nix/var/nix/daemon-socket

    cp ${passwdFile} $out/etc/passwd
    cp ${groupFile} $out/etc/group
    cp ${usersJson} $out/etc/users.json
    cp ${activationsJson} $out/etc/activations.json
    cp ${entrypointJson} $out/etc/entrypoint.json
    cp ${daemonsJson} $out/etc/daemons.json
    echo -e "experimental-features = nix-command flakes\nsandbox = false" > $out/etc/nix/nix.conf

    ln -s ${pkgs.coreutils}/bin/env $out/usr/bin/env

    ${builtins.concatStringsSep "\n" (map (src: "cp ${src.path} $out/etc/nixcfg/${src.name}") configSources)}

    ${builtins.concatStringsSep "\n" (
      map (u: "mkdir -p $out/home/${u.name}") userList
    )}

    mkdir -p $out${userPartitionMount} $out/tmp
    chmod 1777 $out/tmp
  '';

  # Permissions for directories that need specific ownership
  perms =
    map (u: {
      path = configTree;
      regex = "/home/${u.name}";
      mode = "0755";
      uid = u.uid;
      gid = u.uid;
    }) userList;
in

n2c.buildImage {
  name = imageName;
  tag = "latest";
  maxLayers = 125;

  copyToRoot = [
    (pkgs.buildEnv {
      name = "image-root";
      paths = [
        pkgs.dockerTools.binSh
        pkgs.dockerTools.caCertificates
        configTree
      ]
      ++ system.packages
      ++ (builtins.attrValues homeActivationPackages);
      pathsToLink = [ "/" ];
    })
  ];

  inherit perms;

  config = ociConfig // {
    Entrypoint = [ "${entrypoint}" ];
  };
}
