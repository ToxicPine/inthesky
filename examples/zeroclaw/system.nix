{ pkgs, pkgs-unstable, mkScript, ... }:

{
  imageName = "lazycoder";

  config = {
    ExposedPorts = {
      "3000/tcp" = { };
    };
  };

  entrypoint = {
    name = "opencode";
    command = pkgs-unstable.opencode;
    args = [ "web" "--hostname" "0.0.0.0" "--port" "3000" "--cors" "*" ];
    user = "user";
  };

  daemons = [
    # command = a derivation with bin/${name}, or a .nix path that produces one
    # use mkScript for simple shell scripts, or point to a .nix for full control
    # optional: args = [ "--flag" "value" ];
    { name = "user-rebuild"; command = mkScript ./lib/user-rebuild.sh; user = "*"; }
    { name = "setup-opencode-agenda"; command = mkScript ./lib/setup-opencode-agenda.sh; user = "*"; }
    { name = "setup-ambit-cli"; command = mkScript ./lib/setup-ambit-cli.sh; user = "*"; }
  ];

  packages = with pkgs; [
    bashInteractive
    bzip2
    coreutils
    diffutils
    file
    findutils
    gawk
    gnugrep
    gnused
    gnutar
    gzip
    inetutils
    jq
    less
    ncurses
    nix
    procps
    psmisc
    ripgrep
    rsync
    tree
    unzip
    util-linux
    which
    xz
    zip
  ];
}
