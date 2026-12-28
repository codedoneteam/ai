# Общие имена образов для запуска и сборки. Всегда указываем полное имя реестра.
readonly IMAGE_NAMESPACE=docker.io/evgenzt
readonly HONCHO_VERSION=3.9.0

check_image_name() {
  local name="$1" suffix
  suffix="${name#"$IMAGE_NAMESPACE"/}"
  if [[ "$suffix" == "$name" || ! "$suffix" =~ ^[a-z0-9][a-z0-9._-]*:[a-zA-Z0-9_][a-zA-Z0-9_.-]*$ ]]; then
    printf 'Допустимы только образы %s с явным тегом. Получено %s\n' "$IMAGE_NAMESPACE" "$name" >&2
    return 2
  fi
}

select_service_images() {
  local arch="${1:-}"
  if [[ -z "$arch" ]]; then
    if [[ "$ENGINE" == podman ]]; then
      arch="$("$ENGINE" info --format '{{.Host.Arch}}')" || return 1
    else
      arch="$("$ENGINE" info --format '{{.Architecture}}')" || return 1
    fi
  fi
  case "$arch" in
    amd64|x86_64) IMAGE_ARCH=amd64 ;;
    arm64|aarch64) IMAGE_ARCH=arm64 ;;
    *) echo "Неподдерживаемая архитектура контейнеров: $arch" >&2; return 1 ;;
  esac
  CODEX_IMAGE="$IMAGE_NAMESPACE/codex:$IMAGE_ARCH"
  FUNES_IMAGE="$IMAGE_NAMESPACE/funes:$IMAGE_ARCH"
  PI_IMAGE="$IMAGE_NAMESPACE/pi:$IMAGE_ARCH"
  PI_LORA_IMAGE="$IMAGE_NAMESPACE/pi-inkling-lora"
  WEBUI_IMAGE="$IMAGE_NAMESPACE/open-webui:$IMAGE_ARCH"
  BROWSER_IMAGE="$IMAGE_NAMESPACE/playwright-mcp:$IMAGE_ARCH"
  SEARXNG_IMAGE="$IMAGE_NAMESPACE/searxng:$IMAGE_ARCH"
  EMBEDDINGS_IMAGE="$IMAGE_NAMESPACE/ollama-embeddings:$IMAGE_ARCH"
  HONCHO_IMAGE="$IMAGE_NAMESPACE/aiu7-honcho:$HONCHO_VERSION-$IMAGE_ARCH"
  HONCHO_MCP_IMAGE="$IMAGE_NAMESPACE/aiu7-honcho-mcp:$HONCHO_VERSION-$IMAGE_ARCH"
  HONCHO_DB_IMAGE="$IMAGE_NAMESPACE/aiu7-honcho-db:pg15-$IMAGE_ARCH"
  HONCHO_REDIS_IMAGE="$IMAGE_NAMESPACE/redis:8.2-alpine-$IMAGE_ARCH"
}

# У этих моделей тег latest пока содержит только AMD64.
model_cpu_image() {
  case "${3:-$IMAGE_ARCH}/$1" in
    arm64/inkling-2-mini-q4|arm64/qwen25-coder-14b|arm64/qwen3-coder-30b) printf '%s:arm64' "${2%:*}" ;;
    *) printf '%s' "$2" ;;
  esac
}
