#!/usr/bin/env bash
# Создаёт отдельные образы моделей Ollama и сервисов.
# Никогда не загружает модели в Docker volume; каждый образ Ollama содержит только один весовой набор.
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CATALOG="$ROOT/models/catalog.tsv"
ENGINE=docker
MULTIARCH=no
PUSH=no
TARGET=all
ONE_MODEL=''

usage() {
  cat <<'HELP'
./build.sh                         собрать все образы локально
./build.sh --engine podman         собрать все образы через Podman на Mac M1
./build.sh --models                собрать только модельные образы Ollama
./build.sh --services              собрать образы сервисов, включая Machinist
./build.sh --model gpt-oss-20b     собрать ровно 1 модель
./build.sh --multiarch             Docker Buildx: linux/amd64+arm64, сразу --push в реестр
./build.sh --push                  публикация локально собранных образов в реестр
./build.sh --help                  эта помощь

Теги Ollama берутся из models/catalog.tsv. Для --push/--multiarch сначала docker login.
HELP
}
while (($#)); do
  case "$1" in
    --engine) [[ $# -ge 2 ]] || { echo 'Требуется имя движка'; exit 2; }; ENGINE="$2"; shift 2 ;;
    --models) TARGET=models; shift ;;
    --services) TARGET=services; shift ;;
    --model) [[ $# -ge 2 ]] || { echo 'Требуется ID модели'; exit 2; }; TARGET=model; ONE_MODEL="$2"; shift 2 ;;
    --multiarch) MULTIARCH=yes; PUSH=yes; shift ;;
    --push) PUSH=yes; shift ;;
    --help|-h) usage; exit 0 ;;
    *) echo "Неизвестный параметр: $1" >&2; usage >&2; exit 2 ;;
  esac
done
case "$ENGINE" in docker|podman) ;; *) echo 'Движок: docker|podman' >&2; exit 2 ;; esac
if [[ "$MULTIARCH" == yes && "$ENGINE" != docker ]]; then
  echo 'Мультиплатформенная сборка в этом скрипте рассчитана на Docker Buildx.' >&2
  exit 2
fi
command -v "$ENGINE" >/dev/null 2>&1 || { echo "Не найдена команда $ENGINE" >&2; exit 1; }
"$ENGINE" info >/dev/null 2>&1 || { echo "Не работает $ENGINE daemon / VM" >&2; exit 1; }
if [[ "$MULTIARCH" == yes ]]; then
  docker buildx version >/dev/null 2>&1 || { echo 'Требуется Docker Buildx'; exit 1; }
fi

build_image() {
  local image="$1" file="$2" model="${3:-}" args=() platforms=linux/amd64,linux/arm64
  if [[ -n "$model" ]]; then args=(--build-arg "MODEL=$model"); fi
  if [[ "$model" == muse-glimmer-1.5:30b-q4_K ]]; then
    args+=(--build-arg OLLAMA_IMAGE=docker.io/ollama/ollama:0.40.24)
  fi
  if [[ "$model" == qwen38-flash-next-coder:iq1-m ]]; then
    file=Dockerfile.qwen38-coder
    platforms=linux/amd64
    if [[ "$MULTIARCH" != yes ]]; then args+=(--platform linux/amd64); fi
  fi
  [[ -f "$ROOT/$file" ]] || { echo "Отсутствует: $file" >&2; return 1; }
  echo "Сборка: $image ${model:+(модель: $model)}"
  if [[ "$MULTIARCH" == yes ]]; then
    docker buildx build --platform "$platforms" --progress plain --push \
      -f "$ROOT/$file" ${args[@]+"${args[@]}"} -t "$image" "$ROOT"
  else
    "$ENGINE" build -f "$ROOT/$file" ${args[@]+"${args[@]}"} -t "$image" "$ROOT"
    if [[ "$PUSH" == yes ]]; then "$ENGINE" push "$image"; fi
  fi
}

build_one() {
  local desired="$1" id tag image size found=no
  while IFS='|' read -r id tag image size; do
    [[ -n "$id" ]] || continue
    if [[ "$id" == "$desired" || "$tag" == "$desired" ]]; then
      build_image "$image" Dockerfile.ollama "$tag"
      found=yes
      break
    fi
  done < "$CATALOG"
  [[ "$found" == yes ]] || { echo "Неизвестная модель: $desired" >&2; return 2; }
}

if [[ "$TARGET" == model ]]; then
  build_one "$ONE_MODEL"
else
  if [[ "$TARGET" == all || "$TARGET" == models ]]; then
    while IFS='|' read -r id tag image size; do
      [[ -n "$id" ]] || continue
      build_image "$image" Dockerfile.ollama "$tag"
    done < "$CATALOG"
  fi
  if [[ "$TARGET" == all || "$TARGET" == services ]]; then
    build_image evgenzt/codex:latest Dockerfile.codex
    build_image evgenzt/pi:latest Dockerfile.pi
    "$ROOT/pi/build-lora.sh" "$ENGINE" evgenzt/pi-inkling-lora:latest ghcr.io/ggml-org/llama.cpp:server "$MULTIARCH" "$PUSH"
    build_image evgenzt/machinist:latest Dockerfile.machinist
    build_image evgenzt/open-webui:latest Dockerfile.webui
    build_image evgenzt/ollama-embeddings:latest Dockerfile.ollama nomic-embed-text
    build_image evgenzt/playwright-mcp:latest Dockerfile.browser
    build_image evgenzt/searxng:latest Dockerfile.searxng
  fi
fi
echo 'Готово: запрошенные образы собраны.'
