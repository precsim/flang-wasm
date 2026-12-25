{
  description = "LLVM Flang for WebAssembly";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/d2459b10f99a84d4807eb2be29a0bb2ff2330323";
  };

  outputs = { self, nixpkgs }:
    let
      llvmRevision = "c2d615152b29ddd6efab74ed8be773078d3f9595";
      emscriptenVersion = "5.0.7";
      allSystems =
        [ "x86_64-linux" "aarch64-linux" "x86_64-darwin" "aarch64-darwin" ];

      # Helper to provide system-specific attributes
      forAllSystems = f:
        nixpkgs.lib.genAttrs allSystems (system:
          f {
            pkgs = import nixpkgs { inherit system; };
            inherit system;

            flang-source = nixpkgs.legacyPackages.${system}.fetchgit {
              url = "https://github.com/r-wasm/llvm-project";
              rev = llvmRevision;
              hash = "sha256-JUcyNRL+yVw5n3HqPdFFEQFB7VnV9vyaziN57dd8h+w=";
            };
          });

    in {
      packages = forAllSystems ({ pkgs, flang-source, ... }:
        let
          # Nixpkgs 26.05 carries the same 5.0.x npm lockfile, but packages
          # Emscripten 5.0.6 against LLVM 22. Reuse its packaging and npm
          # dependency derivation while pinning the 5.0.7 source and LLVM 23.
          emscriptenPinned = (pkgs.emscripten.override {
            llvmPackages = pkgs.llvmPackages_23;
          }).overrideAttrs (old: {
            version = emscriptenVersion;
            src = pkgs.fetchFromGitHub {
              owner = "emscripten-core";
              repo = "emscripten";
              rev = emscriptenVersion;
              hash = "sha256-EZYjaTja0rojl27UYFbhjHpSBvWu6Vlr6Xe7S+5C4Xc=";
            };
            buildPhase = pkgs.lib.replaceStrings [
              ''sed -i -e "s/EXPECTED_LLVM_VERSION = 23/EXPECTED_LLVM_VERSION = 22/g" tools/shared.py''
            ] [ "true" ] old.buildPhase;
          });
        in
        assert emscriptenPinned.version == emscriptenVersion;
        {
        default = pkgs.stdenv.mkDerivation {
          name = "flang-wasm";
          src = self;

          nativeBuildInputs = with pkgs; [
            cacert # Needed for git clone to work on https repos
            cmake
            emscriptenPinned
            git
            libxml2
            llvmPackages_18.bintools
            llvmPackages_18.clang
            ninja
            nodejs
            python3
            gnutar
            zstd
            zlib
          ];

          # The automatic configuration by stdenv.mkDerivation tries to do some
          # cmake configuration, which causes the build to fail.
          dontConfigure = true;

          buildPhase = ''
            if [ ! -d $(pwd)/.emscripten_cache-${pkgs.emscripten.version} ]; then
              cp -R ${pkgs.emscripten}/share/emscripten/cache/ $(pwd)/.emscripten_cache-${pkgs.emscripten.version}
              chmod u+rwX -R $(pwd)/.emscripten_cache-${pkgs.emscripten.version}
            fi
            export EM_CACHE=$(pwd)/.emscripten_cache-${pkgs.emscripten.version}
            echo emscripten cache dir: $EM_CACHE

            CMAKE_BUILD_PARALLEL_LEVEL=$NIX_BUILD_CORES make \
              SOURCE=${flang-source} \
              LLVM_SOURCE_REVISION=${llvmRevision} \
              EMSCRIPTEN_VERSION=${emscriptenVersion} \
              PREFIX=$out \
              FLANG_WASM_CMAKE_VARS="-DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ -DLLVM_USE_LINKER=lld -DCMAKE_CXX_FLAGS=-DFLANG_WASM32_ABI"
          '';

          installPhase = ''
            make SOURCE=${flang-source} LLVM_SOURCE_REVISION=${llvmRevision} EMSCRIPTEN_VERSION=${emscriptenVersion} PREFIX=$out install
          '';
        };
      });

      # Development environment output
      devShells = forAllSystems ({ pkgs, system, ... }: {
        default = pkgs.mkShell {

          # Get the nativeBuildInputs from packages.default
          inputsFrom = [ self.packages.${system}.default ];

          # Any additional Nix packages provided in the environment
          packages = with pkgs; [ nodejs python3 gnutar zstd ];

          # This is a workaround for nix emscripten cache directory not being
          # writable. Borrowed from:
          # https://discourse.nixos.org/t/improving-an-emscripten-yarn-dev-shell-flake/33045
          # Issue at https://github.com/NixOS/nixpkgs/issues/139943
          #
          # Also note that `nix develop` must be run in the top-level directory
          # of the project; otherwise this script will create the cache dir
          # inside of the current working dir. Currently there isn't a way to
          # the top-level dir from within this file, but there is an open issue
          # for it. After that issue is fixed and the fixed version of nix is in
          # widespread use, we'll be able to use
          # https://github.com/NixOS/nix/issues/8034
          shellHook = ''
            if [ ! -d $(pwd)/.emscripten_cache-${pkgs.emscripten.version} ]; then
              cp -R ${pkgs.emscripten}/share/emscripten/cache/ $(pwd)/.emscripten_cache-${pkgs.emscripten.version}
              chmod u+rwX -R $(pwd)/.emscripten_cache-${pkgs.emscripten.version}
            fi
            export EM_CACHE=$(pwd)/.emscripten_cache-${pkgs.emscripten.version}
            echo emscripten cache dir: $EM_CACHE
          '';
        };
      });
    };
}
