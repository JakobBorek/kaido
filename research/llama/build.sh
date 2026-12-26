#!/bin/bash
# Builds llama-server as one static file with the Metal source inside, so it can ship in the app.
# Fetches the sources and the build tools into this folder the first time. scripts/build_app.sh then
# takes it from build/runtime.      research/llama/build.sh
source "$(dirname "$0")/../../scripts/lib.sh"
cd "$(dirname "${BASH_SOURCE[0]}")"
release=v1.2.0 commit=7b923e60af99239b876f33c192b736623ab573cf
[[ -x .venv/bin/cmake ]] || { python3 -m venv .venv && .venv/bin/pip -q install cmake ninja pillow; }
[[ -d vendor ]] || git -c advice.detachedHead=false clone -q --depth 1 --branch "$release" \
  https://github.com/ggml-org/llama.cpp vendor
[[ "$(git -C vendor rev-parse HEAD)" == "$commit" ]] || fail "vendor isn't llama.cpp $release"
# A saved point every so many tokens, so a page that has changed in the middle is only read from there on.
git -C vendor apply --reverse --check "$PWD/checkpoints.patch" 2>/dev/null || git -C vendor apply "$PWD/checkpoints.patch"
export PATH="$PWD/.venv/bin:$PATH"
cmake -S vendor -B build -G Ninja -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 \
  -DGGML_NATIVE=OFF -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON \
  -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_SERVER=ON \
  -DLLAMA_OPENSSL=OFF -DLLAMA_BUILD_UI=OFF -DLLAMA_USE_PREBUILT_UI=OFF -DLLAMA_BUILD_APP=OFF
with_build_slot cmake --build build --target llama-server -j "$BUILD_JOBS"
if otool -L build/bin/llama-server | tail -n +2 | grep -vE '^\s/(usr/lib|System)/'; then
  fail "llama-server needs libraries that aren't part of macOS"
fi
mkdir -p "$ROOT/build/runtime"
cp build/bin/llama-server "$ROOT/build/runtime/"
say "Ready for scripts/build_app.sh: build/runtime/llama-server"
