#!/bin/sh
# Run on GX10 from the deployment directory. Optional argument reuses a pinned build.
set -eu
cd "$(dirname "$0")"
python3 - <<'PY'
import guard
allowed, reason = guard.admission()
if not allowed:
    raise SystemExit("Installation postponed: " + reason)
print(reason)
PY
revision=5922450fbce1ed9d1648babd0d5ac4520055b436
source_dir=${1:-"$PWD/source"}
if [ ! -d "$source_dir/.git" ]; then
    git init "$source_dir"
    git -C "$source_dir" remote add origin https://github.com/ggml-org/whisper.cpp.git
fi
if ! git -C "$source_dir" rev-parse --verify HEAD >/dev/null 2>&1; then
    git -C "$source_dir" fetch --depth 1 origin "$revision"
    git -C "$source_dir" checkout --detach FETCH_HEAD
fi
test "$(git -C "$source_dir" rev-parse HEAD)" = "$revision"
PATH=/usr/local/cuda/bin:$PATH cmake -S "$source_dir" -B "$source_dir/build" \
    -DGGML_CUDA=ON -DCMAKE_CUDA_ARCHITECTURES=121 \
    -DCMAKE_BUILD_TYPE=Release -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_EXAMPLES=ON
cmake --build "$source_dir/build" --target whisper-server -j 12
mkdir -p runtime models
cp -a "$source_dir/build/bin/whisper-server" "$source_dir/build/bin/"lib*.so* runtime/
cp "$source_dir/LICENSE" runtime/WHISPER-LICENSE
fetch_model() {
    model_file="models/$1"
    model_url=$2
    model_sha=$3
    if printf '%s  %s\n' "$model_sha" "$model_file" | sha256sum -c --status; then
        return
    fi
    curl -fL --retry 2 -o "$model_file.part" "$model_url"
    printf '%s  %s\n' "$model_sha" "$model_file.part" | sha256sum -c -
    mv "$model_file.part" "$model_file"
}
fetch_model ggml-large-v3-turbo-q5_0.bin \
    https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin \
    394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2
fetch_model ggml-silero-v5.1.2.bin \
    https://huggingface.co/ggml-org/whisper-vad/resolve/main/ggml-silero-v5.1.2.bin \
    29940d98d42b91fbd05ce489f3ecf7c72f0a42f027e4875919a28fb4c04ea2cf
docker compose build
docker compose up -d
