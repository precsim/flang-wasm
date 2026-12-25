# LLVM Flang for WebAssembly

This repository contains tools to build a patched version of [LLVM's](https://llvm.org) `flang` compiler that can be used to compile Fortran sources for WebAssembly. A pre-built Fortran runtime library is also built for WebAssembly using [Emscripten](https://emscripten.org).

## What's included

* A `Makefile` that downloads, builds and installs the `flang` compiler from a [patched LLVM](https://github.com/r-wasm/llvm-project) source. Use the `PREFIX` make variable to control the installation directory (default, `"."`). Once installed, the `$(PREFIX)/host/bin/` directory will contain `flang`. The `$(PREFIX)/host/llvm/bin/` directory will contain Emscripten's LLVM tools with `wasm-ld` replaced by the patched version, for use as `EM_LLVM_ROOT`. The `$(PREFIX)/wasm/` directory will contain a pre-built Fortran runtime library compiled for WebAssembly, for use with Emscripten.

* A `Dockerfile`, which can be used to build a Docker container with LLVM Flang and the WebAssembly Fortran runtime library installed under the directory `/opt/flang`.

* A Nix flake file, `flake.nix`, which can be used to build LLVM Flang and the WebAssembly Fortran runtime library as a Nix package.

## Reproducible toolchain build

The canonical source and SDK inputs are recorded in [`toolchain.lock.json`](toolchain.lock.json).
The Makefile fetches the exact `r-wasm/llvm-project` commit in that lock file;
it does not follow the moving `wasm` branch. The Nix flake uses the same LLVM
revision and the checked-in `flake.lock` pins nixpkgs. Both builds require
Emscripten 5.0.7 and target `wasm32-unknown-emscripten`.

Emscripten 5.0.7's bundled LLVM 23 does not include the `stdatomic.h` header used by Emscripten libc. The pinned Clang 18 host resource header is supplied through a narrow `EMCC_CFLAGS` include overlay; its SHA-256 is recorded in the release manifest. The package carries that header at `host/include/clang-compat/stdatomic.h`; consumers set `EMCC_CFLAGS` to include this directory.

The checked-in wasm32 ABI patch specializes `iso_c_binding` for Emscripten's
ILP32 data model (`long`, `size_t`, and pointer-sized kinds). Make applies
the patch idempotently and Nix applies the same patch with `applyPatches`; its
SHA-256 is recorded in the toolchain lock and release manifest.

On Ubuntu 24.04, install Clang/LLD 18, CMake, Ninja, Git, libxml2, zlib, Python,
and zstd, then activate Emscripten 5.0.7. Build and qualify the package with:

```sh
make download
make all
make install
FLANG_PREFIX="$PWD" bash scripts/qualify.sh
python3 scripts/package_toolchain.py \
  --prefix "$PWD" --output dist --version local \
  --llvm-revision c2d615152b29ddd6efab74ed8be773078d3f9595 \
  --emscripten-version 5.0.7 \
  --qualification-report qualification-report.txt
```

The install layout is `host/bin/flang`, `host/llvm/bin/`,
`host/include/flang/`, and `wasm/lib/libFortranRuntime.a`. The Emscripten LLVM
tools are copied into the installation so `EM_LLVM_ROOT` remains valid after
the archive is extracted. The package manifest records source and SDK revisions,
compiler/runtime identities, host build tools, build configuration, and GitHub
Actions provenance. The archive has a SHA-256 sidecar.

`.github/workflows/build.yml` builds on GitHub-hosted Ubuntu runners, caches the
LLVM build by source/configuration hashes, and runs the compiler/module, C/Fortran
ABI, runtime intrinsic, static-link, and Node/WebAssembly execution checks before
uploading artifacts. A GitHub Release is created only for a
`flang-wasm-v*` tag after that same job succeeds. The release contains the
`.tar.zst` package, checksum, manifest, and qualification report.

`.github/workflows/build.yml` also builds the Nix package and requires that check
to pass before publishing a release. `flake.lock` pins nixpkgs, and the flake
packages the exact Emscripten 5.0.7 source against LLVM 23. The test workflow
checks Nix evaluation and qualification scripts. Release CI runs on GitHub-hosted runners inside the digest-pinned Ubuntu
24.04 image, enforcing Clang 18, CMake 3.28 or newer, Ninja 1.11 or newer, and
Emscripten 5.0.7. The manifest records the exact resolved host package versions.
The Ubuntu archive is fixed to snapshot `20261214T000000Z`.
The Docker convenience build uses that same image digest and a pinned emsdk
manager revision.

## What is this project used for?

The `flang` compiler is used as part of the build process for [webR](https://webr.r-wasm.org) to compile Fortran sources for WebAssembly. Compiling LLVM takes a long time and is fairly resource intensive. By building LLVM independently with a Docker container and/or Nix package, the result is cached and improves the performance of webR's CI scripts.

### Do I need this package to build webR?

Downloading this project as a Docker container or Nix package can shorten the time needed to build webR, but it is not required. WebR will compile LLVM from source in the build tree if it is not provided with Fortran compiler tools.

### Can I use this project to build WebAssembly packages for webR?

No, this project does not contain a version of R configured for use with WebAssembly, which is required to build R packages. To build R packages, either build [webR](https://github.com/r-wasm/webr) from source, or use a [Docker image containing a fully pre-built version of webR](https://github.com/r-wasm/webr#building-with-docker).
