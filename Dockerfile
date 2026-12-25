ARG BASE=ubuntu:24.04@sha256:9a04f13b3f80ef056361e30868593b1cfd2279fe19e4081cb93a90bf56819d6a
FROM $BASE
ENV DEBIAN_FRONTEND=noninteractive TZ=UTC
ARG EMSCRIPTEN_VERSION=5.0.7
ARG EMSDK_REVISION=8a318c8b9a41a21936328f0fdff3498d46b7b518

# Install prerequisites for building LLVM, R, and webR wasm system libraries
RUN apt-get update && apt-get -y install --no-install-recommends ca-certificates && \
    echo 'APT::Snapshot "20261214T000000Z";' > /etc/apt/apt.conf.d/50snapshot && \
    apt-get update && apt-get -y install --no-install-recommends \
    build-essential \
    ca-certificates \
    clang \
    cmake \
    curl \
    gfortran \
    gh \
    git \
    gnupg \
    gperf \
    jq \
    libbz2-dev \
    libcurl4-openssl-dev \
    libglib2.0-dev-bin \
    liblzma-dev \
    libpcre2-dev \
    libssl-dev \
    libxml2-dev \
    libz-dev \
    lld \
    ninja-build \
    pkg-config \
    python3 \
    python3-setuptools \
    quilt \
    sqlite3 \
    sudo \
    tzdata \
    unzip \
    xz-utils \
    wget

# Install emsdk
RUN git clone https://github.com/emscripten-core/emsdk.git /opt/emsdk && \
    git -C /opt/emsdk checkout --detach "${EMSDK_REVISION}"
WORKDIR /opt/emsdk
RUN ./emsdk install "${EMSCRIPTEN_VERSION}" && \
    ./emsdk activate "${EMSCRIPTEN_VERSION}"

# Build LLVM flang
COPY Makefile /root/flang-wasm/Makefile
COPY patches/ /root/flang-wasm/patches/
RUN . /opt/emsdk/emsdk_env.sh && unset EM_CONFIG && \
    mkdir -p /opt/emscripten-compat-headers && \
    install -m 644 "$(clang -print-resource-dir)/include/stdatomic.h" /opt/emscripten-compat-headers/stdatomic.h && \
    export EMCC_CFLAGS="-I/opt/emscripten-compat-headers" && \
    export EM_CACHE=/root/.emscripten_cache && mkdir -p "$EM_CACHE" && \
    cd /root/flang-wasm && \
    make PREFIX="/opt/flang" FLANG_WASM_CMAKE_VARS="-DCMAKE_C_COMPILER=clang \
        -DCMAKE_CXX_COMPILER=clang++ -DLLVM_USE_LINKER=lld -DCMAKE_CXX_FLAGS=-DFLANG_WASM32_ABI" && \
    make PREFIX="/opt/flang" install

# Clean up
RUN . /opt/emsdk/emsdk_env.sh && unset EM_CONFIG && \
    mkdir -p /opt/emscripten-compat-headers && \
    install -m 644 "$(clang -print-resource-dir)/include/stdatomic.h" /opt/emscripten-compat-headers/stdatomic.h && \
    export EMCC_CFLAGS="-I/opt/emscripten-compat-headers" && \
    export EM_CACHE=/root/.emscripten_cache && emcc --clear-cache
RUN rm -rf /root/flang-wasm /opt/emsdk/downloads/*
RUN apt-get clean && rm -rf /var/lib/apt/lists/*

# Squash docker image layers
FROM $BASE
ENV DEBIAN_FRONTEND=noninteractive TZ=UTC
COPY --from=0 / /
ENV EMCC_CFLAGS="-I/opt/flang/host/include/clang-compat"
SHELL ["/bin/bash", "-c"]

