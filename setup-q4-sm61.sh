#!/bin/sh
# hotrod-q4: one-command build of the Qwen4-35B-A3B (q4_lite) engine for Pascal / GTX 10-series
# (sm_61, e.g. GTX 1080 Ti).  Needs CUDA >= 12.x nvcc on PATH and cmake >= 3.24.
# For the model side (trunk view, pack, PLE) see docs/QWEN4_35B.md section 2; docs/HOTROD-Q4.md section "Run".
set -e
ARCH="${1:-61-real}"                      # 60-real for GP100/Tesla P; pass a list like "61-real;70" for a mixed fleet
BUILD="${2:-build-q4-sm61}"
command -v nvcc >/dev/null || { echo "nvcc not on PATH (CUDA >= 12.x required)"; exit 1; }
cmake -S engine -B "$BUILD" -G Ninja -DCMAKE_BUILD_TYPE=Release \
      -DSTRATA_ENABLE_CUDA=ON -DSTRATA_NATIVE_EXPERTS=ON -DSTRATA_BUILD_TESTS=OFF \
      -DSTRATA_EXPERIMENTAL_SM60=ON -DCMAKE_CUDA_ARCHITECTURES="$ARCH" \
      -DSTRATA_GEOMETRY=q4_lite
cmake --build "$BUILD" --target strata -j "$(nproc)"
echo "built: $BUILD/strata — run it through terminal/serve with a q4_lite run config (docs/HOTROD-Q4.md)"
