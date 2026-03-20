# inthesky

A Nix flake library for building Docker images that run full NixOS + Home Manager environments in the cloud. Built on [nix2container](https://github.com/nlewo/nix2container) for fast, incremental image builds.

## Why

Coding agents and interactive development tools — Claude Code, [OpenClaw](https://github.com/openclaw), Cursor, language servers — expect a real Linux environment: shells, compilers, language runtimes, dotfiles, persistent home directories, system daemons, and the full Unix toolchain.

inthesky lets you define that full environment in Nix and deploy it as a container to cloud platforms like [Fly.io](https://fly.io).

The result is a persistent, cloud-hosted computer you can hand to an agent or drop a developer into — fully configured, ready to use, and easy to update.

**Example Use Cases:**

- You can give an agentic AI assistant like [OpenClaw](https://github.com/openclaw) a persistent Linux environment with all the tools it needs to autonomously write, run, and iterate on code
- You can spin up a cloud devshell for the Claude Code or Gemini Code TUI — batteries included
- You can provide isolated, per-user NixOS environments for a shared development server

## What It Does

- Builds OCI container images from Nix
- Provides per-user Home Manager environments with persistent home directories
- Runs background daemons and foreground processes with user isolation
- Auto-detects config drift and rebuilds Home Manager on boot

## Usage

Your project will have a handful of files.

```
my-env/
├── flake.nix         # wires everything together, calls inthesky
├── system.nix        # the image: packages, daemons, exposed ports
├── home.nix          # shared dotfiles and tools every user gets
└── users/
    └── alice.nix     # one file per user account
```

### Step 1 — the flake

The `flake.nix` is mostly boilerplate. It pulls in nixpkgs, home-manager, etc, then hands them off to inthesky. 

The parts you'll actually care about are the last few lines:

```nix
# flake.nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-25.11";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";
    home-manager = {
      url = "github:nix-community/home-manager/release-25.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    inthesky.url = "github:ToxicPine/inthesky";
  };

  outputs = inputs:
    let
      system = "x86_64-linux";
      pkgs = inputs.nixpkgs.legacyPackages.${system};
      pkgs-unstable = inputs.nixpkgs-unstable.legacyPackages.${system};
    in
    inputs.inthesky.lib.mkFlake {
      inherit system pkgs;
      home-manager = inputs.home-manager;
      userPartitionMount = "/data";
      extraArgs = { inherit pkgs-unstable; };
      systemConfig = import ./system.nix;
      sharedHomeConfig = ./home.nix;
      userConfig = ./users;
    };
}
```

`userPartitionMount` is the path to the persistent filesystem where user data lives — Fly.io calls it `/data`, other platforms may differ. Anything under that path can change and survives redeploys; the rest of the container is ephemeral and rebuilt from scratch.

The other three arguments — `systemConfig`, `sharedHomeConfig`, `userConfig` — point to the files described below.

### Step 2 — `system.nix` (the image)

This is where you define what the container *is*: what's installed at the system level, what process runs in the foreground, and any background daemons. 

Think of it as your Dockerfile replacement.

```nix
{ pkgs, pkgs-unstable, mkScript, ... }:

{
  imageName = "my-image";

  # System packages available everywhere in the container
  packages = with pkgs; [ coreutils git nix curl ];

  # The main foreground process — what the container "does"
  entrypoint = {
    name = "my-app";
    command = pkgs.my-app;       # any nix derivation with a bin/
    args = [ "--port" "3000" ];
    user = "alice";
  };

  # Background processes that start before the entrypoint
  daemons = [
    { name = "my-daemon"; command = mkScript ./lib/my-daemon.sh; user = "*"; }
  ];

  # OCI image config — exposed ports, env vars, labels, etc.
  config = {
    ExposedPorts = { "3000/tcp" = { }; };
  };
}
```

Daemon `command`s need to be Nix derivations — packages that Nix knows how to build and run. 

This is sometimes overkill, so inthesky provides `mkScript`: just point it at a shell script and it hands you back a derivation. That's what you see in the example above. 

If you do need full control over a daemon's dependency closure, you can point `command` at a `.nix` file directly. 

See the [Daemons](#daemons) section for both patterns.

### Step 3 — `home.nix` (shared user environment)

This is the base Home Manager config that every user in the container inherits. Put tools, shell config, and dotfiles here that should be available to everyone.

```nix
{ pkgs, ... }:

{
  home.stateVersion = "25.11";
  programs.home-manager.enable = true;
  programs.bash.enable = true;
  home.packages = with pkgs; [ git vim htop ];
}
```

This is plain Home Manager — any option from the [Home Manager manual](https://nix-community.github.io/home-manager/options.xhtml) works here.

### Step 4 — `users/` (accounts)

One `.nix` file per user account. The filename becomes the username. At minimum you just need a UID:

```nix
# users/alice.nix
{
  uid = 1000;
}
```

If a user needs something beyond the shared `home.nix`, you can override or extend it inline:

```nix
# users/alice.nix
{
  uid = 1000;
  home = { pkgs, ... }: {
    programs.git.userName = "Alice";
    programs.git.userEmail = "alice@example.com";
    home.packages = with pkgs; [ nodejs python3 ];
  };
}
```

You can also pass an attrset directly as `userConfig` in the flake instead of using a directory.

### Step 5 — build and deploy

```sh
nix build

# Load into local Docker
nix run .#default.copyToDockerDaemon

# Or push directly to a registry
nix run .#default.copyToRegistry -- docker://registry.example.com/my-image:latest
```

See [`examples/zeroclaw/`](examples/zeroclaw/) for a complete working example deploying to Fly.io, including the `fly.toml`.

## Daemons

Daemons are background processes that start before the main entrypoint. Each one needs a `command` — any Nix derivation with a `bin/` output.

**`mkScript`** is a helper for turning a shell script into a package:

```nix
# Simple — script has no special runtime dependencies
{ name = "my-daemon"; command = mkScript ./lib/my-daemon.sh; user = "*"; }

# With dependencies — they'll be on PATH when the script runs
{ name = "my-daemon"; command = mkScript { script = ./lib/my-daemon.sh; deps = [ pkgs.git pkgs.jq ]; }; user = "*"; }
```

For more complex daemons that need their own full dependency closure, point to a `.nix` file instead:

```nix
# lib/my-daemon.nix
{ pkgs }:
pkgs.writeShellApplication {
  name = "my-daemon";
  runtimeInputs = with pkgs; [ curl jq ];
  text = ''
    source ${./helpers.sh}
    run_daemon
  '';
}
```

```nix
# in system.nix
{ name = "complex-daemon"; command = ./lib/my-daemon.nix; user = "alice"; }
```

The `user` field controls who the daemon runs as:

| Value | Behavior |
|---|---|
| `"alice"` | runs once, as alice |
| `["alice" "bob"]` | runs once per listed user |
| `"*"` | runs once per every defined user |
| omitted | runs as root |

## OCI Image Config

The `config` field in `system.nix` accepts native [OCI image config](https://github.com/opencontainers/image-spec/blob/main/config.md) keys. inthesky merges your values with its own defaults:

- `Env` — your values are appended after the defaults (`PATH`, `NIX_PAGER`, `NIX_PATH`, `HOME`)
- `Volumes` — merged with the `userPartitionMount` volume
- `Entrypoint` — always managed by inthesky; don't set this manually
- Everything else (`ExposedPorts`, `Labels`, `WorkingDir`, etc.) — passed through as-is

## Runtime Behavior

The container entrypoint runs in order:

1. Mounts an ephemeral overlayfs on `/nix` — resets on redeploy, but lets users run `nix-env -i` without bloating the image layer
2. Starts the Nix daemon
3. For each user: bind-mounts their persistent home directory from the volume, then activates Home Manager
4. Detects config drift (if Home Manager config changed since last boot) and rebuilds if needed
5. Starts background daemons
6. Execs the foreground entrypoint
