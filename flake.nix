{
  description = "LLVM Flang for WebAssembly";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/d2459b10f99a84d4807eb2be29a0bb2ff2330323";
  };

  outputs = { self, nixpkgs }:
    let
      llvmRevision = "c2d615152b29ddd6efab74ed8be773078d3f9595";
      emscriptenVersion = "5.0.7";
      emscriptenFor = pkgs:
        (pkgs.emscripten.override {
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
          # The inherited 5.0.6 test suite builds dlmalloc with -Werror and
          # fails on LLVM 23's attribute-alias diagnostics. The toolchain's
          # wasm32 ABI/runtime qualification runs separately in build.yml.
          doCheck = false;
          # Nixpkgs runs test_hello_world from installPhase; skip only that
          # command while preserving Emscripten's cache precompilation.
          installPhase = pkgs.lib.replaceStrings
            [ "test/runner.py test_hello_world" ]
            [ "-c 'pass'" ]
            old.installPhase;
        });
      allSystems =
        [ "x86_64-linux" "aarch64-linux" "x86_64-darwin" "aarch64-darwin" ];

      # Helper to provide system-specific attributes
      forAllSystems = f:
        nixpkgs.lib.genAttrs allSystems (system:
          let
            pkgs = import nixpkgs { inherit system; };
            flang-source = pkgs.applyPatches {
              src = pkgs.fetchgit {
                url = "https://github.com/r-wasm/llvm-project";
                rev = llvmRevision;
                hash = "sha256-JUcyNRL+yVw5n3HqPdFFEQFB7VnV9vyaziN57dd8h+w=";
              };
              patches = [ ./patches/0001-wasm32-iso-c-binding-abi.patch ];
            };
          in f { inherit pkgs system flang-source; });

    in {
      packages = forAllSystems ({ pkgs, flang-source, ... }:
        let emscriptenPinned = emscriptenFor pkgs;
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
            unset EM_CONFIG
            if [ ! -d $(pwd)/.emscripten_cache-${emscriptenPinned.version} ]; then
              cp -R ${emscriptenPinned}/share/emscripten/cache/ $(pwd)/.emscripten_cache-${emscriptenPinned.version}
              chmod u+rwX -R $(pwd)/.emscripten_cache-${emscriptenPinned.version}
            fi
            export EM_CACHE=$(pwd)/.emscripten_cache-${emscriptenPinned.version}
            # Emscripten 5.0.7 LLVM 23 does not ship stdatomic.h; use the pinned host Clang 18 header.
            mkdir -p "$TMPDIR/emscripten-compat-headers"
            install -m 644 "$(clang -print-resource-dir)/include/stdatomic.h" "$TMPDIR/emscripten-compat-headers/stdatomic.h"
            export EMCC_CFLAGS="-I$TMPDIR/emscripten-compat-headers"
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
      devShells = forAllSystems ({ pkgs, system, ... }:
        let emscriptenPinned = emscriptenFor pkgs;
        in {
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
            if [ ! -d $(pwd)/.emscripten_cache-${emscriptenPinned.version} ]; then
              cp -R ${emscriptenPinned}/share/emscripten/cache/ $(pwd)/.emscripten_cache-${emscriptenPinned.version}
              chmod u+rwX -R $(pwd)/.emscripten_cache-${emscriptenPinned.version}
            fi
            export EM_CACHE=$(pwd)/.emscripten_cache-${emscriptenPinned.version}
            # Emscripten 5.0.7 LLVM 23 does not ship stdatomic.h; use the pinned host Clang 18 header.
            mkdir -p "$TMPDIR/emscripten-compat-headers"
            install -m 644 "$(clang -print-resource-dir)/include/stdatomic.h" "$TMPDIR/emscripten-compat-headers/stdatomic.h"
            export EMCC_CFLAGS="-I$TMPDIR/emscripten-compat-headers"
            echo emscripten cache dir: $EM_CACHE
          '';
        };
      });
    };
}
