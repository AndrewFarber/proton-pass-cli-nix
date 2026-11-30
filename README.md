# proton-pass-cli-nix

[![build](https://github.com/AndrewFarber/proton-pass-cli-nix/actions/workflows/build.yml/badge.svg)](https://github.com/AndrewFarber/proton-pass-cli-nix/actions/workflows/build.yml)

Nix flake that packages the Proton Pass CLI (`pass-cli`) for Linux from
Proton's official prebuilt binary. The binary is downloaded from `proton.me`
at build time. This repo contains no redistributed binaries.

Supports `x86_64-linux` and `aarch64-linux`. The CLI is GPL-3.0-licensed
([source](https://github.com/protonpass/pass-cli)), but this package uses
Proton's prebuilt binary.

> [!NOTE]
> This is an unofficial community packaging, not affiliated with or endorsed
> by Proton AG.

## Try it

```sh
nix run github:AndrewFarber/proton-pass-cli-nix -- --help
nix run github:AndrewFarber/proton-pass-cli-nix -- login
```

## Use in a NixOS / Home Manager flake

```nix
inputs.proton-pass-cli.url = "github:AndrewFarber/proton-pass-cli-nix";
inputs.proton-pass-cli.inputs.nixpkgs.follows = "nixpkgs";  # optional

# then either
home.packages = [ inputs.proton-pass-cli.packages.${pkgs.stdenv.hostPlatform.system}.default ];
# or
nixpkgs.overlays = [ inputs.proton-pass-cli.overlays.default ];  # -> pkgs.proton-pass-cli
```

The overlay **replaces** nixpkgs' own `proton-pass-cli` (see below) with
this package.

`packages` is built against this flake's locked nixpkgs (`nixos-unstable`)
unless you set `follows`.

### How this differs from nixpkgs' `proton-pass-cli`

nixpkgs already has `proton-pass-cli`. It builds the CLI from the
`protonpass/pass-cli` source with nixpkgs' Rust toolchain. This flake instead
takes the binary Proton builds and tests (patched with `autoPatchelfHook`),
and follows Proton's releases daily, not on the nixpkgs update cadence. Both
install the `pass-cli` command, so install only one of them.

## Sign-in and session storage

`pass-cli login` signs in through your browser (or use
`pass-cli login --pat <token>` for a personal access token). By default the
session key is kept in the Secret Service keyring, which the CLI talks to over
D-Bus directly, so a Secret Service provider (GNOME Keyring, KeePassXC,
KWallet, ...) must be running and unlocked. For headless machines, see
upstream's docs on the `PROTON_PASS_KEY_PROVIDER` environment variable.

## What the package adds

- **No update check.** The binary lives read-only in the Nix store, so its
  self-update (`pass-cli update`) can't work. The wrapper sets
  `PROTON_PASS_NO_UPDATE_CHECK=1` (as nixpkgs does); set it to something
  else in your environment to override. Update through this flake instead.
- **Shell completions** for bash, fish and zsh, generated at build time with
  `pass-cli completions <shell>`.

## How it works

Proton lists the current stable CLI release in
<https://proton.me/download/pass-cli/versions.json> (the manifest its
`install.sh` reads): version and per-platform binary URLs with SHA-256
checksums.

1. [`sources.json`](sources.json) pins one binary per architecture by URL and
   SHA-256, and [`package.nix`](package.nix) fetches it with `fetchurl`.
2. `package.nix` sets the ELF interpreter and RPATH with `autoPatchelf` (the
   Rust binary links only against glibc and `libgcc_s`) and wraps it.
3. The build runs `pass-cli --version` and checks the version it reports.

## Updates

`.github/workflows/update.yml` runs daily:

1. `.github/update-sources.sh` reads `versions.json` (stable channel only).
   For a new version it downloads each binary, checks it against the SHA-256
   from the manifest, checks the ELF architecture, and checks that the binary
   embeds the expected version (`<version> (<commit>)`). It refuses an
   unknown manifest `formatVersion`, a version older than the one pinned, a
   pinned version whose checksum changed upstream, URLs outside
   `https://proton.me/download/pass-cli/<version>/`, and architectures that
   disagree on the version.
2. If anything changed, the package is built for both architectures
   (`build.yml`; aarch64 on GitHub's `ubuntu-24.04-arm` runner).
3. Only if the build passes, the new `sources.json` is committed to `main`.
   If `main` moved while the run was building, the commit is skipped (that
   combination was never built), and the next run starts over. The workflow
   only runs from `main`.

`.github/workflows/update-lock.yml` does the same weekly with
`nix flake update nixpkgs` for `flake.lock`.

To update locally instead: `just update` (Proton Pass CLI) or
`just update-lock` (nixpkgs), then `just build`.

The workflows run with read-only tokens. Only the final commit jobs get
`contents: write`, and every action is pinned to a commit SHA (Dependabot
proposes bumps). Those commit jobs push straight to `main`, so branch
protection on `main` must allow `github-actions[bot]` to push.

## Development

```sh
git clone https://github.com/AndrewFarber/proton-pass-cli-nix
cd proton-pass-cli-nix
direnv allow   # or: nix develop
```

The dev shell provides `just`, the lint tools, and `curl`/`jq` for the
update script. The repo ships an `.envrc` (`use flake`), so with
[direnv](https://direnv.net) and nix-direnv the shell loads automatically on
`cd`. Without direnv, enter it with `nix develop` or prefix commands with
`nix develop -c` (e.g. `nix develop -c just update`).

`just` lists the recipes: `lint`, `fmt`, `check`, `build`, `run`, `update`,
`update-lock`.

## Known limitations

- **No signatures upstream.** Proton signs neither `versions.json` nor the
  CLI binaries. Trust rests on TLS to `proton.me` plus the SHA-256 in the
  manifest. Once pinned, Nix enforces the checksum, and the update script
  refuses downgrades and changed checksums.
- **Only the latest release is listed.** `versions.json` carries a single
  version, so there is no way to pick an older one from the manifest.
- **Linux only.** Proton also ships macOS and Windows builds; this flake
  packages the glibc Linux ones.
