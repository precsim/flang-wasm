#!/usr/bin/env python3
"""Create a versioned, self-contained Flang WebAssembly toolchain archive."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import pathlib
import shutil
import subprocess
import tempfile


def sha256(path: pathlib.Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def command_version(command: list[str]) -> str:
    result = subprocess.run(command, check=True, text=True, capture_output=True)
    return (result.stdout or result.stderr).splitlines()[0].strip()


def package_versions(packages: list[str]) -> dict[str, str]:
    result = subprocess.run(
        ["dpkg-query", "-W", "-f=${Package}=${Version}\n", *packages],
        check=True,
        text=True,
        capture_output=True,
    )
    return dict(line.split("=", 1) for line in result.stdout.splitlines())


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--prefix", type=pathlib.Path, required=True)
    parser.add_argument("--output", type=pathlib.Path, required=True)
    parser.add_argument("--version", required=True)
    parser.add_argument("--llvm-revision", required=True)
    parser.add_argument("--emscripten-version", required=True)
    parser.add_argument("--target", default="wasm32-unknown-emscripten")
    parser.add_argument("--lock", type=pathlib.Path, default=pathlib.Path("toolchain.lock.json"))
    parser.add_argument("--qualification-report", type=pathlib.Path, required=True)
    args = parser.parse_args()

    prefix = args.prefix.resolve()
    output = args.output.resolve()
    compiler = prefix / "host/bin/flang"
    linker = prefix / "host/llvm/bin/wasm-ld"
    runtime = prefix / "wasm/lib/libFortranRuntime.a"
    stdatomic_header = prefix / "host/include/clang-compat/stdatomic.h"
    modules = sorted((prefix / "host/include/flang").glob("*.mod"))
    report = args.qualification_report.resolve()
    for required in (compiler, linker, runtime, report, stdatomic_header):
        if not required.is_file():
            raise SystemExit(f"required package input missing: {required}")
    if not os.access(compiler, os.X_OK) or not os.access(linker, os.X_OK):
        raise SystemExit("compiler and wasm-ld must be executable")
    if not modules:
        raise SystemExit("no Fortran module files were installed")
    report_text = report.read_text(encoding="utf-8")
    if "FLANG_WASM_QUALIFICATION=pass" not in report_text:
        raise SystemExit("qualification report does not contain the required pass marker")

    lock = json.loads(args.lock.read_text(encoding="utf-8"))
    recorded_header_hash = os.environ.get("STDATOMIC_HEADER_SHA256")
    if recorded_header_hash and sha256(stdatomic_header) != recorded_header_hash:
        raise SystemExit("packaged stdatomic.h does not match the pinned host Clang header")

    if lock["llvm_revision"] != args.llvm_revision:
        raise SystemExit("requested LLVM revision does not match toolchain.lock.json")
    if lock["emscripten_version"] != args.emscripten_version:
        raise SystemExit("requested Emscripten version does not match toolchain.lock.json")
    if lock["target_triple"] != args.target:
        raise SystemExit("requested target does not match toolchain.lock.json")

    repository_root = pathlib.Path(__file__).resolve().parent.parent
    source_patches = []
    for patch in lock["patches"]:
        patch_path = repository_root / patch["path"]
        actual_hash = sha256(patch_path)
        if actual_hash != patch["sha256"]:
            raise SystemExit(f"source patch checksum mismatch: {patch_path}")
        source_patches.append({"path": patch["path"], "sha256": actual_hash})

    output.mkdir(parents=True, exist_ok=True)
    archive_name = "flang-wasm-linux-x86_64.tar.zst"
    archive = output / archive_name
    with tempfile.TemporaryDirectory(prefix="flang-wasm-package-") as temporary:
        stage = pathlib.Path(temporary)
        shutil.copytree(prefix / "host", stage / "host", symlinks=True)
        shutil.copytree(prefix / "wasm", stage / "wasm", symlinks=True)
        shutil.copy2(report, stage / "qualification-report.txt")

        run_id = os.environ.get("GITHUB_RUN_ID", "local")
        repository = os.environ.get("GITHUB_REPOSITORY", "local")
        commit = os.environ.get("GITHUB_SHA", "unknown")
        run_url = (
            f"https://github.com/{repository}/actions/runs/{run_id}"
            if run_id != "local" else None
        )
        manifest = {
            "schema_version": 1,
            "toolchain_version": args.version,
            "llvm_source": {
                "repository": lock["llvm_repository"],
                "commit": args.llvm_revision,
            },
            "source_patches": source_patches,
            "emscripten_sdk_version": args.emscripten_version,
            "emscripten_compatibility": {
                "stdatomic_header_provider": "host Clang resource headers",
                "stdatomic_header_sha256": sha256(stdatomic_header),
            },
            "emsdk_manager_revision": lock["emsdk_manager_revision"],
            "target_triple": args.target,
            "build_configuration": lock["build_configuration"],
            "nix_build_validation": {"nixpkgs_revision": lock["nixpkgs_revision"]},
            "host_build": {
                "runner": lock["host_build"]["runner"],
                "container_image": lock["build_container_image"],
                "apt_snapshot": lock["apt_snapshot"],
                "clang": command_version(["clang", "--version"]),
                "lld": command_version(["lld", "--version"]),
                "cmake": command_version(["cmake", "--version"]),
                "ninja": command_version(["ninja", "--version"]),
                "emscripten": command_version(["emcc", "--version"]),
                "bootstrap_packages": package_versions(lock["host_build"]["bootstrap_packages"]),
                "apt_packages": package_versions(lock["host_build"]["apt_packages"]),
            },
            "compiler": {
                "path": "host/bin/flang",
                "version": command_version([str(compiler), "--version"]),
            },
            "runtime_archive": {
                "path": "wasm/lib/libFortranRuntime.a",
                "sha256": sha256(runtime),
                "size_bytes": runtime.stat().st_size,
            },
            "fortran_modules": [
                {"path": f"host/include/flang/{item.name}", "sha256": sha256(item)}
                for item in modules
            ],
            "provenance": {
                "repository": repository,
                "commit": commit,
                "workflow": os.environ.get("GITHUB_WORKFLOW", "local"),
                "run_id": run_id,
                "run_url": run_url,
            },
        }
        (stage / "manifest.json").write_text(
            json.dumps(manifest, indent=2, sort_keys=True) + "\n", encoding="utf-8"
        )
        tar = subprocess.Popen(
            ["tar", "-cf", "-", "-C", str(stage), "host", "wasm",
             "manifest.json", "qualification-report.txt"],
            stdout=subprocess.PIPE,
        )
        assert tar.stdout is not None
        zstd = subprocess.run(
            ["zstd", "-T0", "-19", "-o", str(archive)],
            stdin=tar.stdout,
            check=False,
        )
        tar.stdout.close()
        tar_status = tar.wait()
        if tar_status != 0 or zstd.returncode != 0:
            raise SystemExit("failed to create zstd toolchain archive")

    checksum = sha256(archive)
    (output / f"{archive_name}.sha256").write_text(
        f"{checksum}  {archive_name}\n", encoding="ascii"
    )
    (output / "manifest.json").write_text(
        json.dumps(manifest, indent=2, sort_keys=True) + "\n", encoding="utf-8"
    )
    shutil.copy2(report, output / "qualification-report.txt")
    print(f"ARCHIVE={archive}")
    print(f"SHA256={checksum}")


if __name__ == "__main__":
    main()
