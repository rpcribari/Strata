#!/bin/bash
# Build the gfx906 platinum graft (rp prompt-path stack + MMQ) on the ROCm 10.1 base with its bundled clang 24.
# Run from the repo root; needs Docker (image: mixa3607/rocm-gfx906:10.1-complete on Docker Hub).
# The engine lands at build-graft/strata.  -DSTRATA_MMQ=ON restores llama.cpp's MMQ prompt kernels (removed from
# upstream in 0.2.16) — the repacked-GEMM prompt path rides on MMQ's gather and planning infrastructure.
set -euo pipefail
SRC="$(cd "$(dirname "$0")" && pwd)"
BUILD=build-graft
exec >>"$SRC/$BUILD.log" 2>&1
echo "=== graft build start $(date)"
mkdir -p /home/rpcribari/.ccache-bisect
docker run --rm \
  --cpuset-cpus 16-31,48-63 \
  -v /home/rpcribari/.ccache-bisect:/home/rpcribari/.ccache-bisect \
  -e CCACHE_DIR=/home/rpcribari/.ccache-bisect -e CCACHE_MAXSIZE=40G \
  -v "$SRC:$SRC" \
  -w "$SRC" \
  -e ROCM_PATH=/opt/rocm -e HIP_PATH=/opt/rocm \
  -e LD_LIBRARY_PATH=/opt/rocm/core-10.1/lib/rocm_sysdeps/lib \
  mixa3607/rocm-gfx906:10.1-complete bash -c "
    set -euo pipefail
    apt-get update -qq && apt-get install -y -qq ccache cmake ninja-build build-essential python3-dev libcurl4-openssl-dev >/dev/null
    /opt/rocm/llvm/bin/clang++ --version | head -1
    cmake -S engine -B $BUILD \
      -G Ninja \
      -DCMAKE_BUILD_TYPE=Release \
      -DSTRATA_HIP_GFX906=ON \
      -DCMAKE_HIP_ARCHITECTURES=gfx906 -DCMAKE_CXX_FLAGS=-DSTRATA_USE_HIP=1 -DCMAKE_CXX_COMPILER_LAUNCHER=ccache -DCMAKE_C_COMPILER_LAUNCHER=ccache -DCMAKE_HIP_COMPILER_LAUNCHER=ccache \
      -DSTRATA_PORTABLE=OFF \
      -DSTRATA_MMQ=ON \
      -DSTRATA_MMQ_KQUANTS=ON \
      -DSTRATA_BUILD_INKLING=OFF \
      -DSTRATA_BUILD_TESTS=OFF \
      -DCMAKE_HIP_COMPILER=/opt/rocm/llvm/bin/clang++ \
      -DCMAKE_C_COMPILER=/opt/rocm/llvm/bin/clang \
      -DCMAKE_CXX_COMPILER=/opt/rocm/llvm/bin/clang++ \
      -DCMAKE_PREFIX_PATH=/opt/rocm
    cmake --build $BUILD -j \"\$(nproc)\" --target strata
  "
sha256sum "$SRC/$BUILD/strata"
echo "=== graft build done $(date)"
