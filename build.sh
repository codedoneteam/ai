#!/usr/bin/env bash
# Создаёт отдельные образы моделей Ollama и сервисов.
# Никогда не загружает модели в Docker volume; каждый образ Ollama содержит только один весовой набор.
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CATALOG="$ROOT/models/catalog.tsv"
source "$ROOT/images.sh"
ENGINE=docker
MULTIARCH=no
PUSH=no
TARGET=all
ONE_MODEL=''
BUILD_DNS_ARGS=()

usage() {
  cat <<'HELP'
./build.sh                         собрать все образы локально
./build.sh --engine podman         собрать все образы через Podman на Mac M1
./build.sh --honcho                собрать Honcho и его зависимости
./build.sh --models                собрать модельные образы Ollama и Strata
./build.sh --services              собрать образы сервисов, включая Honcho
./build.sh --model gpt-oss-20b     собрать ровно 1 модель
./build.sh --strata-model ID        собрать модель Strata для Linux/AMD64 и NVIDIA
./build.sh --multiarch             Docker Buildx: linux/amd64+arm64, сразу --push в реестр
./build.sh --push                  публикация собранных образов в docker.io/evgenzt
./build.sh --help                  эта помощь

Для Podman можно задать AIU_BUILD_DNS=1.1.1.1, если DNS сборочного контейнера недоступен.

Теги Ollama берутся из models/catalog.tsv. Для --push/--multiarch сначала docker login.
HELP
}
while (($#)); do
  if [[ "$TARGET" == honcho && ( "$1" == --model || "$1" == --models || "$1" == --services ) ]]; then
    echo 'Выбери --honcho отдельно от других целей сборки.' >&2
    exit 2
  fi
  case "$1" in
    --engine) [[ $# -ge 2 ]] || { echo 'Требуется имя движка'; exit 2; }; ENGINE="$2"; shift 2 ;;
    --honcho)
      [[ "$TARGET" == all ]] || { echo 'Выбери --honcho отдельно от других целей сборки.' >&2; exit 2; }
      TARGET=honcho; shift ;;
    --models) TARGET=models; shift ;;
    --services) TARGET=services; shift ;;
    --model) [[ $# -ge 2 ]] || { echo 'Требуется ID модели'; exit 2; }; TARGET=model; ONE_MODEL="$2"; shift 2 ;;
    --strata-model) [[ $# -ge 2 ]] || { echo 'Требуется ID модели'; exit 2; }; TARGET=strata-model; ONE_MODEL="$2"; shift 2 ;;
    --multiarch) MULTIARCH=yes; PUSH=yes; shift ;;
    --push) PUSH=yes; shift ;;
    --help|-h) usage; exit 0 ;;
    *) echo "Неизвестный параметр: $1" >&2; usage >&2; exit 2 ;;
  esac
done
case "$ENGINE" in docker|podman) ;; *) echo 'Движок: docker|podman' >&2; exit 2 ;; esac
if [[ -n "${AIU_BUILD_DNS:-}" ]]; then
  [[ "$ENGINE" == podman ]] || { echo 'AIU_BUILD_DNS поддерживается только с Podman.' >&2; exit 2; }
  BUILD_DNS_ARGS=(--dns "$AIU_BUILD_DNS")
fi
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
  local image="$1" file="$2" model="${3:-}" args=() platforms="${4:-linux/amd64,linux/arm64}"
  check_image_name "$image"
  if [[ -n "$model" ]]; then args=(--build-arg "MODEL=$model"); fi
  if [[ "$file" == Dockerfile.codex || "$file" == Dockerfile.pi ]]; then
    args+=(--build-arg "FUNES_BASE=$FUNES_IMAGE")
  fi
  if [[ "$model" == muse-glimmer-1.5:30b-q4_K ]]; then
    args+=(--build-arg OLLAMA_IMAGE=docker.io/ollama/ollama:0.40.25-rc0)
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
    "$ENGINE" build ${BUILD_DNS_ARGS[@]+"${BUILD_DNS_ARGS[@]}"} -f "$ROOT/$file" ${args[@]+"${args[@]}"} -t "$image" "$ROOT"
    if [[ "$PUSH" == yes ]]; then "$ENGINE" push "$image"; fi
  fi
}

build_model() {
  local id="$1" model="$2" image="$3" arm_image
  check_image_name "$image"
  arm_image="$(model_cpu_image "$id" "$image" arm64)"
  if [[ "$MULTIARCH" == yes && "$arm_image" != "$image" ]]; then
    build_image "$image" Dockerfile.ollama "$model" linux/amd64
    build_image "$arm_image" Dockerfile.ollama "$model" linux/arm64
  else
    build_image "$(model_cpu_image "$id" "$image")" Dockerfile.ollama "$model"
  fi
}

build_one() {
  local desired="$1" id tag image size found=no
  while IFS='|' read -r id tag image size; do
    [[ -n "$id" ]] || continue
    if [[ "$id" == "$desired" || "$tag" == "$desired" ]]; then
      build_model "$id" "$tag" "$image"
      found=yes
      break
    fi
  done < "$CATALOG"
  [[ "$found" == yes ]] || { echo "Неизвестная модель: $desired" >&2; return 2; }
}

build_services() {
  local platform="linux/$IMAGE_ARCH"
  if [[ "$TARGET" != honcho ]]; then
    build_image "$FUNES_IMAGE" Dockerfile.funes '' "$platform"
    build_image "$CODEX_IMAGE" Dockerfile.codex '' "$platform"
    build_image "$PI_IMAGE" Dockerfile.pi '' "$platform"
    "$ROOT/pi/build-lora.sh" "$ENGINE" "$PI_LORA_IMAGE:$IMAGE_ARCH" ghcr.io/ggml-org/llama.cpp:server "$MULTIARCH" "$PUSH" "$platform"
    build_image "$WEBUI_IMAGE" Dockerfile.webui '' "$platform"
    build_image "$BROWSER_IMAGE" Dockerfile.browser '' "$platform"
    build_image "$SEARXNG_IMAGE" Dockerfile.searxng '' "$platform"
  fi
  "$ROOT/honcho/build.sh" "$ENGINE" "$PUSH" "$IMAGE_ARCH"
  if [[ "$TARGET" != honcho || "$PUSH" == yes ]] || ! "$ENGINE" image inspect "$EMBEDDINGS_IMAGE" >/dev/null 2>&1; then
    build_image "$EMBEDDINGS_IMAGE" Dockerfile.ollama nomic-embed-text "$platform"
  fi
}

build_strata_one() {
  local desired="$1" id family build image size url digest file draft_url draft_digest draft_file found=no
  local strata_args=()
  while IFS='|' read -r id family build image size url digest file draft_url draft_digest draft_file; do
    if [[ "$id" == "$desired" ]]; then
      found=yes
      check_image_name "$image"
      [[ -n "$family" && -n "$build" && -n "$url" && -n "$digest" && -n "$file" ]] || { echo 'Неполная запись модели Strata' >&2; return 2; }
      if [[ -n "$draft_url" && ( -z "$draft_digest" || -z "$draft_file" ) ]]; then
        echo 'Неполные параметры черновой модели Strata' >&2; return 2
      fi
      strata_args=(--build-arg "MODEL_FAMILY=$family" --build-arg "MODEL_BUILD=$build"
        --build-arg "MODEL_URL=$url" --build-arg "MODEL_SHA256=$digest" --build-arg "MODEL_FILE=$file"
        --build-arg "DRAFT_URL=$draft_url" --build-arg "DRAFT_SHA256=$draft_digest" --build-arg "DRAFT_FILE=$draft_file")
      if [[ "$MULTIARCH" == yes ]]; then
        docker buildx build --platform linux/amd64 --progress plain --push "${strata_args[@]}" -f "$ROOT/Dockerfile.strata" -t "$image" "$ROOT"
      else
        "$ENGINE" build ${BUILD_DNS_ARGS[@]+"${BUILD_DNS_ARGS[@]}"} --platform linux/amd64 "${strata_args[@]}" -f "$ROOT/Dockerfile.strata" -t "$image" "$ROOT"
        if [[ "$PUSH" == yes ]]; then "$ENGINE" push "$image"; fi
      fi
      break
    fi
  done < "$ROOT/models/strata.tsv"
  [[ "$found" == yes ]] || { echo "Неизвестная модель Strata: $desired" >&2; return 2; }
}

select_service_images
if [[ "$TARGET" == strata-model ]]; then
  build_strata_one "$ONE_MODEL"
elif [[ "$TARGET" == model ]]; then
  build_one "$ONE_MODEL"
elif [[ "$TARGET" == all || "$TARGET" == models ]]; then
  while IFS='|' read -r id tag image size; do
    [[ -n "$id" ]] || continue
    build_model "$id" "$tag" "$image" </dev/null
  done < "$CATALOG"
  while IFS='|' read -r id rest; do
    [[ -n "$id" ]] || continue
    build_strata_one "$id" </dev/null
  done < "$ROOT/models/strata.tsv"
fi
if [[ "$TARGET" == all || "$TARGET" == services || "$TARGET" == honcho ]]; then
  if [[ "$MULTIARCH" == yes ]]; then
    for arch in amd64 arm64; do
      select_service_images "$arch"
      build_services
    done
  else
    build_services
  fi
fi
echo 'Готово: запрошенные образы собраны.'
