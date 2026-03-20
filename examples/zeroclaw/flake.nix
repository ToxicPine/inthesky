{
  description = "zeroclaw — personal AI assistant on Fly.io";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-25.11";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";
    home-manager = {
      url = "github:nix-community/home-manager/release-25.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    inthesky.url = "path:../../";
    zeroclaw-src = {
      url = "github:zeroclaw-labs/zeroclaw/master";
      flake = false;
    };
  };

  outputs =
    inputs:
    let
      system = "x86_64-linux";
      pkgs = inputs.nixpkgs.legacyPackages.${system};
      pkgs-unstable = inputs.nixpkgs-unstable.legacyPackages.${system};

      zeroclaw = pkgs.rustPlatform.buildRustPackage {
        pname = "zeroclaw";
        version = "0.5.3";
        src = inputs.zeroclaw-src;
        cargoLock.lockFile = "${inputs.zeroclaw-src}/Cargo.lock";
        nativeBuildInputs = with pkgs; [ pkg-config ];
        buildInputs = with pkgs; [ openssl ];
        doCheck = false;
        meta.mainProgram = "zeroclawlabs";
      };
    in
    inputs.inthesky.lib.mkFlake {
      inherit system pkgs;
      home-manager = inputs.home-manager;
      userPartitionMount = "/data";
      extraArgs = { inherit pkgs-unstable zeroclaw; };
      systemConfig = import ./system.nix;
      sharedHomeConfig = ./home.nix;
      userConfig = ./users;
    };
}
