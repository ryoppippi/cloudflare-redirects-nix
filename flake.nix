{
  description = "Nix library to generate Cloudflare _redirects from TOML or Nix lists";

  nixConfig = {
    extra-substituters = [ "https://ryoppippi.cachix.org" ];
    extra-trusted-public-keys = [
      "ryoppippi.cachix.org-1:b2LbtWNvJeL/qb1B6TYOMK+apaCps4SCbzlPRfSQIms="
    ];
  };

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    # NOTE(2026-12-04): Keep repo-hooks on its own nixpkgs. Its hk then matches the build on ryoppippi.cachix.org instead of compiling locally.
    repo-hooks.url = "github:x-ryoppippi/repo-hooks.nix";
    treefmt-nix.url = "github:numtide/treefmt-nix";
  };

  outputs =
    {
      nixpkgs,
      repo-hooks,
      treefmt-nix,
      ...
    }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "x86_64-darwin"
        "aarch64-darwin"
      ];
      forAllSystems = nixpkgs.lib.genAttrs systems;
      hasRepoHooks = system: repo-hooks.packages ? ${system};

      treefmtEval =
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        treefmt-nix.lib.evalModule pkgs {
          projectRootFile = "flake.nix";
          programs = {
            nixfmt.enable = true;
            deadnix.enable = true;
            statix.enable = true;
          };
          settings.formatter.oxfmt = {
            command = "${pkgs.oxfmt}/bin/oxfmt";
            includes = [
              "*.md"
              "*.yml"
              "*.yaml"
              "*.json"
              "*.jsonc"
              "*.toml"
            ];
            excludes = [ ];
          };
        };

      repoHooks =
        system:
        let
          treefmt = nixpkgs.lib.getExe (treefmtEval system).config.build.wrapper;
        in
        repo-hooks.lib.mkRepoHooks {
          pkgs = nixpkgs.legacyPackages.${system};
          # NOTE(2026-12-04): Config-based hooks need git 2.54 or later, newer than the git in this flake's nixpkgs, so the hooks are registered with repo-hooks' git.
          inherit (repo-hooks.inputs.nixpkgs.legacyPackages.${system}) git;
          inherit (repo-hooks.packages.${system}) hk;
          schema = "${repo-hooks.inputs.hk}/pkl/Config.pkl";
          checkSrc = ./.;
          settings.hooks.pre-commit = {
            fix = true;
            stash = "git";
            steps.treefmt = {
              glob = "**/*";
              check = "${treefmt} --fail-on-change --no-cache {{files}}";
              fix = "${treefmt} {{files}}";
            };
          };
        };
    in
    {
      lib = import ./lib { inherit (nixpkgs) lib; };

      formatter = forAllSystems (system: (treefmtEval system).config.build.wrapper);

      checks = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        nixpkgs.lib.optionalAttrs (hasRepoHooks system) {
          repo-hooks = (repoHooks system).check;
        }
        // {
          default = pkgs.callPackage ./test { };

          formatting = (treefmtEval system).config.build.check ./.;

          typos =
            pkgs.runCommand "check-typos"
              {
                nativeBuildInputs = [ pkgs.typos ];
                src = ./.;
              }
              ''
                cd $src
                typos
                touch $out
              '';
        }
      );

      devShells = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          hooks = repoHooks system;
        in
        {
          default = pkgs.mkShell (
            {
              packages = [
                pkgs.typos-lsp
                pkgs.nixd
              ]
              ++ nixpkgs.lib.optional (hasRepoHooks system) hooks.runner;
            }
            // nixpkgs.lib.optionalAttrs (hasRepoHooks system) { inherit (hooks) shellHook; }
          );
        }
      );
    };
}
