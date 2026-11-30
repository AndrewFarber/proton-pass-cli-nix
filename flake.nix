{
  description = "Proton Pass CLI (Proton's official prebuilt binary) packaged for Nix";

  # Consumers can set `inputs.proton-pass-cli.inputs.nixpkgs.follows` to
  # build `packages` against their own nixpkgs, or use the overlay.
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      systems = builtins.attrNames (builtins.fromJSON (builtins.readFile ./sources.json));
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
    in
    {
      packages = forAllSystems (pkgs: {
        proton-pass-cli = pkgs.callPackage ./package.nix { };
        default = self.packages.${pkgs.stdenv.hostPlatform.system}.proton-pass-cli;
      });

      # `nix flake check` builds the package for the current system.
      checks = nixpkgs.lib.genAttrs systems (system: {
        inherit (self.packages.${system}) proton-pass-cli;
      });

      overlays.default = final: _prev: {
        proton-pass-cli = final.callPackage ./package.nix { };
      };

      apps = forAllSystems (pkgs: {
        default = {
          type = "app";
          program = nixpkgs.lib.getExe self.packages.${pkgs.stdenv.hostPlatform.system}.default;
          meta.description = "Run the Proton Pass CLI";
        };
      });

      devShells = forAllSystems (pkgs: {
        default = pkgs.mkShellNoCC {
          packages = with pkgs; [
            # lint
            actionlint
            deadnix
            nixfmt
            shellcheck
            statix
            # tasks
            just
            # .github/update-sources.sh
            curl
            jq
          ];
        };
      });

      formatter = forAllSystems (pkgs: pkgs.nixfmt-tree);
    };
}
