#!/bin/bash
# IRIDIUM build recipe (GOLEM, Dec 24 2026). Dockerized, ~25 min.
# Run from anywhere; builds the checkout it lives in. Log: <checkout>/build-ship1208.log
set -euo pipefail
SRC="$(cd "$(dirname "$0")" && pwd)"
LOG="$SRC/build-ship1208.log"
exec >>"$LOG" 2>&1
echo "=== iridium build start $(date) src=$SRC"
docker run --rm --name "iridium-build-$$" \
  -v "$SRC":"$SRC" \
  -w "$SRC" \
  -e ROCM_PATH=/opt/rocm -e HIP_PATH=/opt/rocm \
  -e LD_LIBRARY_PATH=/opt/rocm/core-10.1/lib/rocm_sysdeps/lib \
  mixa3607/rocm-gfx906:10.1-complete bash -c '
    set -euo pipefail
    apt-get update -qq && apt-get install -y -qq cmake ninja-build build-essential >/dev/null
    cmake -S . -B build-ship1208 -G Ninja \
      -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_CXX_COMPILER=/opt/rocm/llvm/bin/clang++ \
      -DCMAKE_HIP_COMPILER=/opt/rocm/llvm/bin/clang++ \
      -DCMAKE_HIP_ARCHITECTURES=gfx906 \
      -DSTRATA_HIP_GFX906=ON -DSTRATA_NATIVE_EXPERTS=ON \
      -DSTRATA_MMQ=ON -DSTRATA_MMQ_KQUANTS=ON \
      -DSTRATA_BUILD_TESTS=OFF
    cmake --build build-ship1208 -j "$(nproc)" --target strata native_expert_bench
  '
echo "=== iridium build done $(date)"
sha256sum "$SRC/build-ship1208/strata"
