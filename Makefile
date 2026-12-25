ROOT ?= $(abspath .)
BUILD ?= $(ROOT)/build
SOURCE ?= $(ROOT)/llvm-project
PREFIX ?= $(ROOT)
CMAKE_BIN := $(shell command -v cmake)

HOST = $(PREFIX)/host
WASM = $(PREFIX)/wasm

LLVM_REPOSITORY ?= https://github.com/r-wasm/llvm-project.git
LLVM_REVISION ?= c2d615152b29ddd6efab74ed8be773078d3f9595
LLVM_SOURCE_REVISION ?= $(LLVM_REVISION)
TARGET ?= wasm32-unknown-emscripten
EMSCRIPTEN_VERSION ?= 5.0.7

FLANG_BIN = $(BUILD)/bin/flang
LLD_BIN = $(BUILD)/bin/lld
FLANG_INCLUDE = $(BUILD)/include/flang
EMSCRIPTEN_LLVM_ROOT := $(shell env -u EM_LLVM_ROOT em-config LLVM_ROOT)
export EM_LLVM_ROOT := $(EMSCRIPTEN_LLVM_ROOT)
RUNTIME_BUILD = $(BUILD)/runtimes

FLANG_WASM_CMAKE_VARS ?= -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ -DLLVM_USE_LINKER=lld -DCMAKE_CXX_FLAGS=-DFLANG_WASM32_ABI

.PHONY: all download flang wasm-runtime install check clean clean-runtime clean-all verify-inputs
all: verify-inputs flang wasm-runtime

# Nix supplies an immutable fetchgit source tree. Ordinary Make builds fetch the
# exact commit into SOURCE and reject an existing checkout at another revision.
download:
	@if [ -d "$(SOURCE)/.git" ]; then \
	  if git -C "$(SOURCE)" remote get-url origin >/dev/null 2>&1; then \
	    git -C "$(SOURCE)" remote set-url origin "$(LLVM_REPOSITORY)"; \
	  else \
	    git -C "$(SOURCE)" remote add origin "$(LLVM_REPOSITORY)"; \
	  fi; \
	  actual=$$(git -C "$(SOURCE)" rev-parse HEAD); \
	  if [ "$$actual" != "$(LLVM_SOURCE_REVISION)" ]; then \
	    git -C "$(SOURCE)" fetch --depth=1 origin "$(LLVM_SOURCE_REVISION)"; \
	    git -C "$(SOURCE)" checkout --detach FETCH_HEAD; \
	  fi; \
	elif [ ! -f "$(SOURCE)/llvm/CMakeLists.txt" ]; then \
	  mkdir -p "$(SOURCE)"; \
	  git -C "$(SOURCE)" init; \
	  git -C "$(SOURCE)" remote add origin "$(LLVM_REPOSITORY)"; \
	  git -C "$(SOURCE)" fetch --depth=1 origin "$(LLVM_SOURCE_REVISION)"; \
	  git -C "$(SOURCE)" checkout --detach FETCH_HEAD; \
	fi
	@if [ -d "$(SOURCE)/.git" ]; then \
	  actual=$$(git -C "$(SOURCE)" rev-parse HEAD); \
	  test "$$actual" = "$(LLVM_SOURCE_REVISION)" || { \
	    echo "LLVM source revision $$actual does not match $(LLVM_SOURCE_REVISION)" >&2; exit 1; }; \
	fi
	@if ! grep -q 'c_size_t = c_int32_t' "$(SOURCE)/flang-rt/lib/runtime/iso_c_binding.f90" || \
	   ! grep -q 'c_unsigned_long = c_uint32_t' "$(SOURCE)/flang-rt/lib/runtime/iso_c_binding.f90"; then \
	  git -C "$(SOURCE)" apply --check --ignore-whitespace "$(ROOT)/patches/0001-wasm32-iso-c-binding-abi.patch"; \
	  git -C "$(SOURCE)" apply --ignore-whitespace "$(ROOT)/patches/0001-wasm32-iso-c-binding-abi.patch"; \
	fi

verify-inputs:
	@echo "CMake executable: $(CMAKE_BIN)"
	@test -x "$(CMAKE_BIN)"
	@test -s "$(shell clang -print-resource-dir)/include/stdatomic.h"
	@command -v emcc >/dev/null
	@command -v em-config >/dev/null
	@command -v emcmake >/dev/null
	@command -v cmake >/dev/null
	@command -v ninja >/dev/null
	@command -v clang >/dev/null
	@clang --version | grep -Eq 'clang version 18([.]|$$)'
	@cmake_version="$$(cmake --version | awk 'NR == 1 { print $$3 }')"; \
	  test "$$(printf '%s\n' 3.28 "$$cmake_version" | sort -V | head -n 1)" = 3.28
	@ninja_version="$$(ninja --version)"; \
	  test "$$(printf '%s\n' 1.11 "$$ninja_version" | sort -V | head -n 1)" = 1.11
	@actual="$$(emcc --version | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -n 1)"; \
	  test "$$actual" = "$(EMSCRIPTEN_VERSION)" || { \
	    echo "Emscripten $$actual found; expected $(EMSCRIPTEN_VERSION)" >&2; exit 1; }

.PHONY: configure-flang
configure-flang: download
	$(CMAKE_BIN) -G Ninja -S $(SOURCE)/llvm -B $(BUILD) \
	  -DCMAKE_INSTALL_PREFIX=$(HOST) \
	  -DCMAKE_BUILD_TYPE=MinSizeRel \
	  -DLLVM_DEFAULT_TARGET_TRIPLE="$(TARGET)" \
	  -DLLVM_TARGETS_TO_BUILD=WebAssembly \
	  '-DLLVM_ENABLE_PROJECTS=clang;flang;mlir;lld' \
	  -DFLANG_INCLUDE_TESTS=OFF \
	  -DFLANG_ENABLE_FLANG_RT=OFF \
	  $(FLANG_WASM_CMAKE_VARS)

flang: configure-flang
	$(CMAKE_BIN) --build $(BUILD) --target flang lld --parallel $(or $(CMAKE_BUILD_PARALLEL_LEVEL),2)

wasm-runtime: flang
	emcmake $(CMAKE_BIN) -G Ninja -S $(SOURCE)/runtimes -B $(RUNTIME_BUILD) \
	  -DCMAKE_BUILD_TYPE=MinSizeRel \
	  -DLLVM_BINARY_DIR=$(BUILD) \
	  -DLLVM_ENABLE_RUNTIMES=flang-rt \
	  -DLLVM_DEFAULT_TARGET_TRIPLE=$(TARGET) \
	  -DCMAKE_Fortran_COMPILER=$(FLANG_BIN) \
	  -DCMAKE_Fortran_COMPILER_WORKS=YES \
	  -DFLANG_RT_INCLUDE_TESTS=OFF \
	  -DFLANG_RT_FORTRAN_MODULES=ON
	$(CMAKE_BIN) --build $(RUNTIME_BUILD) --parallel $(or $(CMAKE_BUILD_PARALLEL_LEVEL),2)

install: all
	mkdir -p $(HOST)/bin $(HOST)/llvm/bin $(HOST)/include/flang $(WASM)/lib
	install -m 755 $(FLANG_BIN) $(HOST)/bin/flang
	install -D -m 644 "$$(clang -print-resource-dir)/include/stdatomic.h" $(HOST)/include/clang-compat/stdatomic.h
	# Copy the SDK tools into the package so EM_LLVM_ROOT remains valid after extraction.
	cp -aL $(EMSCRIPTEN_LLVM_ROOT)/. $(HOST)/llvm/bin/
	chmod -R u+w $(HOST)/llvm/bin
	rm -f $(HOST)/llvm/bin/lld $(HOST)/llvm/bin/wasm-ld
	install -m 755 $(LLD_BIN) $(HOST)/llvm/bin/lld
	ln -s lld $(HOST)/llvm/bin/wasm-ld
	runtime_archive="$$(find $(RUNTIME_BUILD) -name libflang_rt.runtime.a -type f -print -quit)"; \
	  test -n "$$runtime_archive"; install -m 644 "$$runtime_archive" $(WASM)/lib/libFortranRuntime.a
	find $(FLANG_INCLUDE) -type f -exec install -m 644 {} $(HOST)/include/flang/ \; 2>/dev/null || true
	find $(RUNTIME_BUILD) -path '*/finclude/flang/$(TARGET)/*.mod' -type f \
	  -exec install -m 644 {} $(HOST)/include/flang/ \;
	@test -x $(HOST)/bin/flang -a -x $(HOST)/llvm/bin/wasm-ld -a -s $(WASM)/lib/libFortranRuntime.a
	@test -n "$$(find $(HOST)/include/flang -name '*.mod' -print -quit)"

check:
	cmake --build $(BUILD) --target check-all

clean:
	cmake --build $(BUILD) --target clean

clean-runtime:
	rm -rf $(RUNTIME_BUILD)

clean-all:
	rm -rf $(SOURCE) $(BUILD)
