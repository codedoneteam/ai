#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENGINE="${1:?Требуется контейнерный движок}"
IMAGE="${2:?Требуется имя образа}"
BASE="${3:?Требуется базовый образ llama.cpp}"
MULTIARCH="${4:-no}"
PUSH="${5:-no}"
PLATFORMS="${6:-linux/amd64,linux/arm64}"
REVISION=610e917bb610be98cbfd0873ad1f28c56775cea5
EXPECTED=cb4e8974357f1014b161a57533e6aca626fcc55a0f4300ef61c08d671bbb78dc
CACHE="$ROOT/.runtime-settings/pi-inkling-adapter.gguf"
CONTEXT="$(mktemp -d "${TMPDIR:-/tmp}/aiu-pi-lora.XXXXXXXX")"
trap 'rm -rf -- "$CONTEXT"' EXIT
checksum() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | awk '{print $1}'
  else shasum -a 256 "$1" | awk '{print $1}'; fi
}
mkdir -p "$(dirname "$CACHE")"
chmod 700 "$(dirname "$CACHE")"
if [[ ! -f "$CACHE" ]] || [[ "$(checksum "$CACHE")" != "$EXPECTED" ]]; then
  echo 'Загрузка адаптера PI LoRA с Hugging Face...'
  curl -fL --retry 5 --continue-at - -o "$CACHE.partial" \
    "https://huggingface.co/harness-hub/Inkling-2-Mini-pi-adapted-GGUF/resolve/$REVISION/Inkling-2-Mini-pi-adapted-lora-F16.gguf"
  if [[ "$(checksum "$CACHE.partial")" != "$EXPECTED" ]]; then
    rm -f -- "$CACHE.partial"
    echo 'Ошибка контрольной суммы PI LoRA' >&2
    exit 1
  fi
  mv "$CACHE.partial" "$CACHE"
fi
cp "$CACHE" "$CONTEXT/adapter.gguf"
cp "$ROOT/pi/lora-server.sh" "$CONTEXT/lora-server.sh"
if [[ "$MULTIARCH" == yes ]]; then
  docker buildx build --platform "$PLATFORMS" --progress plain --push \
    --build-arg "LLAMA_IMAGE=$BASE" -f "$ROOT/Dockerfile.pi-lora" -t "$IMAGE" "$CONTEXT"
else
  "$ENGINE" build --build-arg "LLAMA_IMAGE=$BASE" -f "$ROOT/Dockerfile.pi-lora" -t "$IMAGE" "$CONTEXT"
  if [[ "$PUSH" == yes ]]; then "$ENGINE" push "$IMAGE"; fi
fi
