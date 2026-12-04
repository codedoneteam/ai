#!/usr/bin/env bash
# Создаёт 11 РАЗДЕЛЬНЫХ образов: 7 моделей Ollama + Codex + WebUI + Browser + SearXNG.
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
./build.sh                         собрать все 11 образов локально
./build.sh --engine podman         собрать все образы через Podman на Mac M1
./build.sh --models                собрать только 7 модельных образов Ollama
./build.sh --services              собрать Codex, WebUI, Playwright MCP, SearXNG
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
  if [[ "$TARGET" == all || "$TARGET" == services ]]; then
    command -v skopeo >/dev/null 2>&1 || { echo 'Для копирования Open WebUI требуется skopeo.' >&2; exit 1; }
  fi
fi

build_image() {
  local image="$1" file="$2" model="${3:-}" args=()
  [[ -f "$ROOT/$file" ]] || { echo "Отсутствует: $file" >&2; return 1; }
  if [[ -n "$model" ]]; then args=(--build-arg "MODEL=$model"); fi
  echo "Сборка: $image ${model:+(модель: $model)}"
  if [[ "$MULTIARCH" == yes ]]; then
    docker buildx build --platform linux/amd64,linux/arm64 --progress plain --push \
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
    if [[ "$MULTIARCH" == yes ]]; then
      skopeo copy --all --preserve-digests \
        docker://ghcr.io/open-webui/open-webui:main-slim docker://docker.io/evgenzt/open-webui:latest
    else
      build_image evgenzt/open-webui:latest Dockerfile.webui
    fi
    build_image evgenzt/playwright-mcp:latest Dockerfile.browser
    build_image evgenzt/searxng:latest Dockerfile.searxng
  fi
fi
echo 'Готово: запрошенные образы собраны.'
