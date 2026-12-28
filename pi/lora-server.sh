#!/bin/sh
set -eu
model_file=$(find /models/blobs -type f -size +1G -print | head -n 1)
if [ -z "$model_file" ]; then
  echo 'Не найден файл весов Inkling в /models/blobs' >&2
  exit 1
fi
exec /app/llama-server -m "$model_file" --lora /opt/pi-adapter/adapter.gguf \
  --host 0.0.0.0 --port 8080 --alias inkling-pi --jinja \
  --ctx-size 32768 --n-gpu-layers "${AIU_GPU_LAYERS:-0}"
