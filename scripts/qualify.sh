#!/usr/bin/env bash
set -euo pipefail

TARGET="${TARGET:-wasm32-unknown-emscripten}"
PREFIX="${FLANG_PREFIX:-$(cd "$(dirname "$0")/.." && pwd)}"
FLANG="${FLANG:-$PREFIX/host/bin/flang}"
RUNTIME="${FLANG_WASM_RUNTIME:-$PREFIX/wasm/lib/libFortranRuntime.a}"
EM_LLVM_ROOT="${EM_LLVM_ROOT:-$PREFIX/host/llvm/bin}"
REPORT="${QUALIFICATION_REPORT:-$PWD/qualification-report.txt}"

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
for tool in "$FLANG" emcc node; do
  command -v "$tool" >/dev/null 2>&1 || die "required tool not found: $tool"
done
[[ -s "$RUNTIME" ]] || die "Fortran runtime archive missing: $RUNTIME"
[[ -d "$EM_LLVM_ROOT" ]] || die "EM_LLVM_ROOT missing: $EM_LLVM_ROOT"

repo="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/modules"
export EM_LLVM_ROOT
export PATH="$PREFIX/host/bin:$EM_LLVM_ROOT:$PATH"

{
  echo "target=$TARGET"
  echo "compiler=$($FLANG --version | head -n 1)"
  echo "emscripten=$(emcc --version | head -n 1)"
  echo "node=$(node --version)"
  echo "runtime_sha256=$(sha256sum "$RUNTIME" | cut -d ' ' -f 1)"
  "$FLANG" --target="$TARGET" --version

  "$FLANG" --target="$TARGET" -O2 -S -emit-llvm \
    "$repo/test/flang_wasm_runtime_smoke.f90" -o "$tmp/runtime.ll"
  grep -n -E -C 3 \
    'FortranAioOutputInteger64|FortranAioInquireLogical|FortranAioInquireInteger64|FortranAioInquireCharacter|FortranAioSetRec|FortranAioSetPos|FortranAValueAt|FortranADescriptorAt|FortranASumInteger8|FortranAReduceInteger8Ref|FortranAReduceInteger8Value|FortranACount|FortranASystemClockCount|FortranASize' \
    "$tmp/runtime.ll" || true

  "$FLANG" --target="$TARGET" -J "$tmp/modules" -c \
    "$repo/test/qualification_module.f90" -o "$tmp/module.o"
  test -s "$tmp/modules/qualification_module.mod"
  "$FLANG" --target="$TARGET" -I "$tmp/modules" -J "$tmp/modules" -c \
    "$repo/test/qualification_interop.f90" -o "$tmp/interop.o"
  emcc -O2 "$repo/test/qualification_interop.c" \
    "$tmp/module.o" "$tmp/interop.o" "$RUNTIME" -lm \
    -Wl,--fatal-warnings -sEXIT_RUNTIME=1 -o "$tmp/interop.js"
  node "$tmp/interop.js" | tee "$tmp/interop-output.txt"
  grep -q '^WASM_FLANG_INTEROP=pass$' "$tmp/interop-output.txt"

  "$FLANG" --target="$TARGET" -O2 -c \
    "$repo/test/flang_wasm_runtime_smoke.f90" -o "$tmp/runtime.o"
  emcc -O2 "$tmp/runtime.o" "$RUNTIME" \
    -Wl,--fatal-warnings -sEXIT_RUNTIME=1 -sNODERAWFS=1 -o "$tmp/runtime.js"
  node "$tmp/runtime.js" | tee "$tmp/runtime-output.txt"
  grep -q 'sum= *15' "$tmp/runtime-output.txt"
  grep -q 'count8= *5' "$tmp/runtime-output.txt"
  grep -q 'pointer= *7 *, *9' "$tmp/runtime-output.txt"
  grep -q 'temporary-stack=' "$tmp/runtime-output.txt"
  grep -q 'integer8= *42' "$tmp/runtime-output.txt"
  grep -q 'sum8= *66' "$tmp/runtime-output.txt"
  grep -q 'reduce8= *66' "$tmp/runtime-output.txt"
  grep -q 'size8= *3' "$tmp/runtime-output.txt"
  grep -q 'direct= *66' "$tmp/runtime-output.txt"
  grep -q 'stream= *66' "$tmp/runtime-output.txt"
  grep -q 'inquire= *F' "$tmp/runtime-output.txt"
  echo 'FLANG_WASM_RUNTIME_SMOKE=pass'
  echo 'FLANG_WASM_QUALIFICATION=pass'
} 2>&1 | tee "$REPORT"
