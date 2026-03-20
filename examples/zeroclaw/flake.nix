{
  description = "zeroclaw — dumbcomputer on Fly.io";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-25.11";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";
    home-manager = {
      url = "github:nix-community/home-manager/release-25.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    inthesky.url = "path:../../";
  };

  outputs =
    inputs:
    let
      system = "x86_64-linux";
      pkgs = inputs.nixpkgs.legacyPackages.${system};
      pkgs-unstable = inputs.nixpkgs-unstable.legacyPackages.${system};
    in
    inputs.inthesky.lib.mkFlake {
      inherit system pkgs pkgs-unstable;
      home-manager = inputs.home-manager;
      systemConfig = import ./system.nix;
      userPartitionMount = "/data";
      sharedHomeConfig = ./home.nix;
      userConfig = ./users;
    };
}
