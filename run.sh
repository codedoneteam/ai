#!/usr/bin/env bash
# Интерактивный запуск Ollama, Open WebUI, Codex, Playwright и SearXNG через docker/podman run.
# НЕТ вызовов Docker Compose и НЕТ файла .env.
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CATALOG="$ROOT/models/catalog.tsv"
SETTINGS="$ROOT/.runtime-settings"
NETWORK=aiu7_net
OLLAMA_NAME=aiu7_ollama
EMBEDDINGS_NAME=aiu7_embeddings
EMBEDDINGS_IMAGE=evgenzt/ollama-embeddings:latest
EMBEDDINGS_MODEL=nomic-embed-text
WEBUI_NAME=aiu7_open_webui
CODEX_NAME=aiu7_codex
WEBUI_IMAGE=evgenzt/open-webui:latest
BROWSER_IMAGE=evgenzt/playwright-mcp:latest
SEARXNG_IMAGE=evgenzt/searxng:latest
BROWSER_NAME=aiu7_browser
SEARCH_NAME=aiu7_searxng
BROWSER_ENDPOINT=http://aiu7_browser:8931/mcp
SEARCH_ENDPOINT='http://aiu7_searxng:8080/search?q=<query>'
SEARXNG_CACHE_VOLUME=aiu7_searxng_cache
CODEX_IMAGE=evgenzt/codex:latest
MACHINIST_IMAGE=evgenzt/machinist:latest
MACHINIST_NAME=aiu7_machinist
MACHINIST_VOLUME=aiu7_machinist_data
WEBUI_VOLUME=aiu7_webui_data
CODEX_VOLUME=aiu7_codex_data
PI_NAME=aiu7_pi
PI_IMAGE=evgenzt/pi:latest
PI_VOLUME=aiu7_pi_data
PI_LORA_NAME=aiu7_pi_lora
PI_LORA_IMAGE=evgenzt/pi-inkling-lora
PI_MODELS_VOLUME=aiu7_pi_inkling_models

mkdir -p "$SETTINGS"
chmod 700 "$SETTINGS"

IDS=(); TAGS=(); IMAGES=(); SIZES=()
while IFS='|' read -r id tag image size; do
  [[ -n "$id" ]] || continue
  IDS+=("$id"); TAGS+=("$tag"); IMAGES+=("$image"); SIZES+=("$size")
done < "$CATALOG"

err() { printf 'Ошибка: %s\n' "$*" >&2; }
note() { printf '\n%s\n' "$*"; }
get_setting() {
  local name="$1" fallback="$2" v=''
  [[ -f "$SETTINGS/$name" ]] && IFS= read -r v < "$SETTINGS/$name" || true
  printf '%s' "${v:-$fallback}"
}
save_setting() { printf '%s\n' "$2" > "$SETTINGS/$1"; chmod 600 "$SETTINGS/$1"; }
ask() {
  local question="$1" fallback="$2" answer=''
  printf '%s [%s]: ' "$question" "$fallback" >&2
  IFS= read -r answer || answer=''
  printf '%s' "${answer:-$fallback}"
}
valid_port() { [[ "$1" =~ ^[0-9]+$ ]] && (( 10#$1 >= 1 && 10#$1 <= 65535 )); }
parse_context_length() {
  local value="$1" factor=1
  case "$value" in
    *[kK]) factor=1024; value="${value%?}" ;;
  esac
  if [[ ! "$value" =~ ^[0-9]{1,10}$ ]] || (( 10#$value < 1 || 10#$value * factor > 2147483647 )); then
    err 'Укажи положительное число токенов, например 16384 или 32K'
    return 2
  fi
  printf '%s' "$((10#$value * factor))"
}
model_index() {
  local desired="$1" n
  for n in "${!IDS[@]}"; do
    if [[ "$desired" == "${IDS[n]}" || "$desired" == "${TAGS[n]}" || "$desired" == "$((n+1))" ]]; then
      printf '%s' "$n"; return 0
    fi
  done
  return 1
}
choose_model() {
  local n choice selected
  note 'Выберите модель (каждая модель находится в своём Docker image):'
  for n in "${!IDS[@]}"; do printf '  %d) %-51s %s\n' "$((n+1))" "${TAGS[n]}" "${SIZES[n]}"; done
  selected="$(get_setting model qwen35-27b)"
  choice="$(ask 'Номер или ID модели' "$selected")"
  MODEL_INDEX="$(model_index "$choice")" || { err "Модель '$choice' не найдена"; exit 2; }
  MODEL_ID="${IDS[MODEL_INDEX]}"
  MODEL_TAG="${TAGS[MODEL_INDEX]}"
  MODEL_IMAGE="${IMAGES[MODEL_INDEX]}"
}
validate_runtime() {
  case "$1" in docker|podman) ;; *) err 'Движок должен быть docker или podman'; exit 2 ;; esac
  command -v "$1" >/dev/null 2>&1 || { err "Команда '$1' не установлена"; exit 1; }
  "$1" info >/dev/null 2>&1 || { err "Не удаётся подключиться к '$1': проверь daemon / podman machine"; exit 1; }
}
select_model_image() {
  if [[ "$GPU" == mac-vulkan ]]; then
    MODEL_IMAGE="${MODEL_IMAGE%:*}:mac-vulkan"
  elif [[ "$MODEL_ID" == muse-glimmer-1.5-q4 && "$GPU" == nvidia ]]; then
    MODEL_IMAGE="${MODEL_IMAGE%:*}:nvidia"
  fi
}
choose_parameters() {
  local val fallback x
  fallback=docker
  command -v docker >/dev/null 2>&1 || fallback=podman
  ENGINE="$(ask 'Движок (docker/podman)' "$(get_setting engine "$fallback")")"
  validate_runtime "$ENGINE"
  choose_model
  GPU="$(ask 'Режим GPU (cpu/nvidia/mac-vulkan)' "$(get_setting gpu cpu)")"
  case "$GPU" in cpu|nvidia|mac-vulkan) ;; *) err 'Режим: cpu, nvidia или mac-vulkan'; exit 2 ;; esac
  select_model_image
  if [[ "$GPU" == mac-vulkan ]]; then
    printf '%s\n' 'ВНИМАНИЕ: Vulkan/Metal на Mac через krunkit экспериментален.' >&2
  fi
  WEBUI_ENABLED="$(ask 'Запускать Open WebUI (yes/no)' "$(get_setting webui yes)")"
  case "$WEBUI_ENABLED" in yes|no) ;; *) err 'Выбери yes или no'; exit 2 ;; esac
  HOST_BIND="$(get_setting bind 127.0.0.1)"
  WEB_PORT="$(get_setting web_port 3000)"
  if [[ "$WEBUI_ENABLED" == yes ]]; then
    HOST_BIND="$(ask 'Адрес Open WebUI (127.0.0.1/0.0.0)' "$HOST_BIND")"
    case "$HOST_BIND" in 127.0.0.1|0.0.0.0) ;; *) err 'Разрешены только 127.0.0.1 и 0.0.0.0'; exit 2 ;; esac
    if [[ "$HOST_BIND" == 0.0.0.0 ]]; then
      err 'Open WebUI будет доступен извне! Используй HTTPS, firewall и защиту регистрации.'
      err 'Ollama API при этом останется только на 127.0.0.1.'
      val="$(ask 'Подтвердить публикацию Open WebUI (yes/no)' no)"
      [[ "$val" == yes ]] || { note 'Отменено. Рекомендуется 127.0.0.1.'; exit 0; }
    fi
    WEB_PORT="$(ask 'Порт Open WebUI на хосте' "$WEB_PORT")"
    valid_port "$WEB_PORT" || { err 'Порт должен быть числом от 1 до 65535'; exit 2; }
  fi
  OLLAMA_PORT="$(ask 'Порт Ollama на хосте' "$(get_setting ollama_port 11434)")"
  valid_port "$OLLAMA_PORT" || { err 'Порт должен быть числом от 1 до 65535'; exit 2; }
  val="$(ask 'Контекстное окно Ollama в токенах (например, 16K или 32768)' "$(get_setting ollama_context_length 32768)")"
  OLLAMA_CONTEXT_LENGTH="$(parse_context_length "$val")"
  if [[ "$WEBUI_ENABLED" == yes && "$WEB_PORT" == "$OLLAMA_PORT" ]]; then
    err 'Порты WebUI и Ollama должны различаться'; exit 2
  fi
  WORKSPACE="$(ask 'Путь к папке с кодом (монтируется в /workspace)' "$(get_setting workspace "$ROOT/workspace")")"
  case "$WORKSPACE" in
    '~') WORKSPACE="$HOME" ;;
    '~/'*) WORKSPACE="$HOME/${WORKSPACE#\~/}" ;;
    /*) ;;
    *) WORKSPACE="$ROOT/$WORKSPACE" ;;
  esac
  # В отличие от named volumes, это именно пользовательская папка хоста.
  # Не создавать её неявно: пользователь должен подтвердить новую папку.
  if [[ ! -d "$WORKSPACE" ]]; then
    val="$(ask "Папки '$WORKSPACE' пока нет. Создать её? (yes/no)" no)"
    [[ "$val" == yes ]] || { err 'Укажи существующую папку для Codex'; exit 2; }
    mkdir -p -- "$WORKSPACE"
  fi
  WORKSPACE="$(cd -- "$WORKSPACE" && pwd -P)"
  printf '  Привязка папки с кодом: %s  ->  /workspace (чтение/запись)\n' "$WORKSPACE" >&2
  if [[ "$ENGINE" == podman && "$(uname -s)" == Darwin ]]; then
    printf '%s\n' '  Podman machine: путь должен быть доступен внутри виртуальной машины (общий каталог macOS).' >&2
  fi
  local codex_default pi_default
  if [[ "$MODEL_ID" == muse-glimmer-1.5-q4 ]]; then
    codex_default=no
    pi_default=yes
  else
    codex_default="$(get_setting codex yes)"
    pi_default="$(get_setting pi no)"
  fi
  CODEX_ENABLED="$(ask 'Запускать контейнер Codex (yes/no)' "$codex_default")"
  case "$CODEX_ENABLED" in yes|no) ;; *) err 'Выбери yes или no'; exit 2 ;; esac
  PI_ENABLED="$(ask 'Запускать контейнер PI (yes/no)' "$pi_default")"
  case "$PI_ENABLED" in yes|no) ;; *) err 'Выбери yes или no'; exit 2 ;; esac
  MACHINIST_ENABLED="$(ask 'Запускать Machinist (yes/no)' "$(get_setting machinist no)")"
  case "$MACHINIST_ENABLED" in yes|no) ;; *) err 'Выбери yes или no'; exit 2 ;; esac
  MACHINIST_PORT="$(get_setting machinist_port 7331)"
  if [[ "$MACHINIST_ENABLED" == yes ]]; then
    MACHINIST_PORT="$(ask 'Порт Machinist на хосте' "$MACHINIST_PORT")"
    valid_port "$MACHINIST_PORT" || { err 'Порт должен быть числом от 1 до 65535'; exit 2; }
    [[ "$MACHINIST_PORT" != "$OLLAMA_PORT" && ( "$WEBUI_ENABLED" != yes || "$MACHINIST_PORT" != "$WEB_PORT" ) ]] || { err 'Порт Machinist должен отличаться от портов Ollama и WebUI'; exit 2; }
  fi
  SEARCH_ENABLED="$(ask 'Включить интернет-поиск SearXNG (yes/no)' "$(get_setting search yes)")"
  case "$SEARCH_ENABLED" in yes|no) ;; *) err 'Выбери yes или no'; exit 2 ;; esac
  BROWSER_ENABLED="$(ask 'Запустить отдельный Headless Browser / Playwright MCP (yes/no)' "$(get_setting browser yes)")"
  case "$BROWSER_ENABLED" in yes|no) ;; *) err 'Выбери yes или no'; exit 2 ;; esac
  if [[ "$BROWSER_ENABLED" == yes && "$CODEX_ENABLED" == yes ]]; then
    CODEX_BROWSER="$(ask 'Подключить Playwright MCP к Codex автоматически? (yes/no)' "$(get_setting codex_browser yes)")"
    case "$CODEX_BROWSER" in yes|no) ;; *) err 'Выбери yes или no'; exit 2 ;; esac
  else
    CODEX_BROWSER=no
  fi
  note 'Итоговые параметры:'
  printf '  Движок: %s\n  Модель: %s\n  Образ: %s\n  GPU: %s\n  WebUI: %s\n' \
    "$ENGINE" "$MODEL_TAG" "$MODEL_IMAGE" "$GPU" "$WEBUI_ENABLED"
  if [[ "$WEBUI_ENABLED" == yes ]]; then printf '  Адрес WebUI: http://%s:%s\n' "$HOST_BIND" "$WEB_PORT"; fi
  printf '  Ollama: http://127.0.0.1:%s\n  Папка с кодом (host -> container): %s -> /workspace (rw)\n  Codex: %s\n  SearXNG: %s\n  Headless Browser: %s\n  Codex + MCP: %s\n' \
    "$OLLAMA_PORT" "$WORKSPACE" "$CODEX_ENABLED" "$SEARCH_ENABLED" "$BROWSER_ENABLED" "$CODEX_BROWSER"
  printf '  Machinist: %s\n' "$MACHINIST_ENABLED"
  printf '  PI: %s\n' "$PI_ENABLED"
  printf '  Контекст Ollama: %s токенов\n' "$OLLAMA_CONTEXT_LENGTH"
  if [[ "$MACHINIST_ENABLED" == yes ]]; then printf '  Адрес Machinist: http://127.0.0.1:%s\n' "$MACHINIST_PORT"; fi
  val="$(ask 'Запустить / обновить контейнеры? (yes/no)' 'yes')"
  [[ "$val" == yes ]] || { note 'Отменено. Контейнеры не изменены.'; exit 0; }
  save_setting engine "$ENGINE"
  save_setting model "$MODEL_ID"
  save_setting gpu "$GPU"
  save_setting webui "$WEBUI_ENABLED"
  save_setting bind "$HOST_BIND"
  save_setting web_port "$WEB_PORT"
  save_setting ollama_port "$OLLAMA_PORT"
  save_setting ollama_context_length "$OLLAMA_CONTEXT_LENGTH"
  save_setting workspace "$WORKSPACE"
  save_setting codex "$CODEX_ENABLED"
  save_setting pi "$PI_ENABLED"
  save_setting machinist "$MACHINIST_ENABLED"
  save_setting machinist_port "$MACHINIST_PORT"
  save_setting search "$SEARCH_ENABLED"
  save_setting browser "$BROWSER_ENABLED"
  save_setting codex_browser "$CODEX_BROWSER"
}
load_saved() {
  ENGINE="$(get_setting engine docker)"
  validate_runtime "$ENGINE"
  MODEL_ID="$(get_setting model qwen35-27b)"
  MODEL_INDEX="$(model_index "$MODEL_ID")" || { err 'Неизвестный сохранённый ID модели'; exit 2; }
  MODEL_TAG="${TAGS[MODEL_INDEX]}"
  MODEL_IMAGE="${IMAGES[MODEL_INDEX]}"
  GPU="$(get_setting gpu cpu)"
  select_model_image
  WEBUI_ENABLED="$(get_setting webui yes)"
  HOST_BIND="$(get_setting bind 127.0.0.1)"
  WEB_PORT="$(get_setting web_port 3000)"
  OLLAMA_PORT="$(get_setting ollama_port 11434)"
  OLLAMA_CONTEXT_LENGTH="$(parse_context_length "$(get_setting ollama_context_length 32768)")"
  WORKSPACE="$(get_setting workspace "$ROOT/workspace")"
  CODEX_ENABLED="$(get_setting codex yes)"
  PI_ENABLED="$(get_setting pi no)"
  MACHINIST_ENABLED="$(get_setting machinist no)"
  MACHINIST_PORT="$(get_setting machinist_port 7331)"
  SEARCH_ENABLED="$(get_setting search yes)"
  BROWSER_ENABLED="$(get_setting browser yes)"
  CODEX_BROWSER="$(get_setting codex_browser yes)"
}
image_present() { "$ENGINE" image inspect "$1" >/dev/null 2>&1; }
ensure_model_image() {
  if [[ "$MODEL_ID" == qwen38-flash-next-coder-iq1-m || ( "$MODEL_ID" == muse-glimmer-1.5-q4 && "$GPU" == nvidia ) ]]; then
    local arch
    [[ "$GPU" != mac-vulkan ]] || { err 'Эта модель доступна только для linux/amd64, без Mac Vulkan'; return 1; }
    if [[ "$ENGINE" == podman ]]; then arch="$("$ENGINE" info --format '{{.Host.Arch}}')"
    else arch="$("$ENGINE" info --format '{{.Architecture}}')"; fi
    case "$arch" in amd64|x86_64) ;; *) err "Для $MODEL_ID в режиме $GPU нужен linux/amd64"; return 1 ;; esac
  fi
  image_present "$MODEL_IMAGE" && return 0
  if [[ "$GPU" == mac-vulkan ]]; then
    note "Загрузка образа Mac Vulkan: $MODEL_IMAGE"
    "$ENGINE" pull "$MODEL_IMAGE"
    image_present "$MODEL_IMAGE" || { err "После загрузки образ не найден: $MODEL_IMAGE"; return 1; }
    return 0
  fi
  note "Образ модели отсутствует локально: $MODEL_IMAGE"
  local answer default_action=build
  if [[ "$MODEL_ID" == muse-glimmer-1.5-q4 ]]; then default_action=pull; fi
  answer="$(ask 'Действие (build/pull/cancel)' "$default_action")"
  case "$answer" in
    build)
      note 'Скачивание весов происходит при сборке, модель сохраняется В СЛОЯХ образа.'
      if [[ "$MODEL_ID" == muse-glimmer-1.5-q4 ]]; then
        "$ROOT/build.sh" --engine "$ENGINE" --model "$MODEL_ID"
        if [[ "$GPU" == nvidia ]]; then "$ENGINE" tag "${MODEL_IMAGE%:*}:latest" "$MODEL_IMAGE"; fi
      else
        local model_dockerfile=Dockerfile.ollama
        if [[ "$MODEL_ID" == qwen38-flash-next-coder-iq1-m ]]; then model_dockerfile=Dockerfile.qwen38-coder; fi
        "$ENGINE" build -f "$ROOT/$model_dockerfile" \
          --build-arg "MODEL=$MODEL_TAG" -t "$MODEL_IMAGE" "$ROOT"
      fi
      ;;
    pull) "$ENGINE" pull "$MODEL_IMAGE" ;;
    cancel) exit 0 ;;
    *) err 'Допустимо: build/pull/cancel'; exit 2 ;;
  esac
  image_present "$MODEL_IMAGE" || { err "Образ $MODEL_IMAGE не найден после операции"; exit 1; }
}
ensure_codex_image() {
  [[ "$CODEX_ENABLED" == yes ]] || return 0
  image_present "$CODEX_IMAGE" && return 0
  note "Образ Codex отсутствует: $CODEX_IMAGE"
  local answer
  answer="$(ask 'Собрать Codex или скачать? (build/pull/cancel)' build)"
  case "$answer" in
    build) "$ENGINE" build -f "$ROOT/Dockerfile.codex" -t "$CODEX_IMAGE" "$ROOT" ;;
    pull) "$ENGINE" pull "$CODEX_IMAGE" ;;
    cancel) exit 0 ;;
    *) err 'Допустимо: build/pull/cancel'; exit 2 ;;
  esac
  image_present "$CODEX_IMAGE" || { err 'Образ Codex не найден'; exit 1; }
}
ensure_optional_image() {
  local image="$1" file="$2" default_action="${3:-build}" answer
  image_present "$image" && return 0
  note "Образ отсутствует: $image"
  answer="$(ask 'Действие (build/pull/cancel)' "$default_action")"
  case "$answer" in
    build) "$ENGINE" build -f "$ROOT/$file" -t "$image" "$ROOT" ;;
    pull) "$ENGINE" pull "$image" ;;
    cancel) exit 0 ;;
    *) err 'Допустимо: build/pull/cancel'; exit 2 ;;
  esac
  image_present "$image" || { err "После операции образ не найден: $image"; return 1; }
}
ensure_webui_image() { ensure_optional_image "$WEBUI_IMAGE" Dockerfile.webui build; }
ensure_embeddings_image() {
  local arch
  if [[ "$ENGINE" == podman ]]; then
    arch="$("$ENGINE" info --format '{{.Host.Arch}}')"
  else
    arch="$("$ENGINE" info --format '{{.Architecture}}')"
  fi
  case "$arch" in
    amd64|x86_64) EMBEDDINGS_IMAGE=evgenzt/ollama-embeddings:amd64 ;;
    arm64|aarch64) EMBEDDINGS_IMAGE=evgenzt/ollama-embeddings:latest ;;
    *) err "Неподдерживаемая архитектура для эмбеддингов: $arch"; return 1 ;;
  esac
  image_present "$EMBEDDINGS_IMAGE" && return 0
  note "Образ эмбеддингов отсутствует: $EMBEDDINGS_IMAGE"
  local answer
  answer="$(ask 'Действие (build/pull/cancel)' build)"
  case "$answer" in
    build) "$ENGINE" build -f "$ROOT/Dockerfile.ollama" --build-arg "MODEL=$EMBEDDINGS_MODEL" -t "$EMBEDDINGS_IMAGE" "$ROOT" ;;
    pull) "$ENGINE" pull "$EMBEDDINGS_IMAGE" ;;
    cancel) exit 0 ;;
    *) err 'Допустимо: build/pull/cancel'; exit 2 ;;
  esac
  image_present "$EMBEDDINGS_IMAGE" || { err 'Образ эмбеддингов не найден'; return 1; }
}
ensure_browser_image() { [[ "$BROWSER_ENABLED" != yes ]] || ensure_optional_image "$BROWSER_IMAGE" Dockerfile.browser; }
ensure_machinist_image() { [[ "$MACHINIST_ENABLED" != yes ]] || ensure_optional_image "$MACHINIST_IMAGE" Dockerfile.machinist; }
ensure_search_image() { [[ "$SEARCH_ENABLED" != yes ]] || ensure_optional_image "$SEARXNG_IMAGE" Dockerfile.searxng; }
ensure_pi_images() {
  [[ "$PI_ENABLED" == yes ]] || return 0
  ensure_optional_image "$PI_IMAGE" Dockerfile.pi build
  [[ "$MODEL_ID" == inkling-2-mini-q4 ]] || return 0
  local tag=latest base=ghcr.io/ggml-org/llama.cpp:server answer
  case "$GPU" in
    nvidia) tag=nvidia; base=ghcr.io/ggml-org/llama.cpp:server-cuda ;;
    mac-vulkan) tag=mac-vulkan; base=ghcr.io/ggml-org/llama.cpp:server-vulkan ;;
  esac
  image_present "$PI_LORA_IMAGE:$tag" && return 0
  answer="$(ask "Образ PI LoRA отсутствует. Действие (build/pull/cancel)" build)"
  case "$answer" in
    build) "$ROOT/pi/build-lora.sh" "$ENGINE" "$PI_LORA_IMAGE:$tag" "$base" ;;
    pull) "$ENGINE" pull "$PI_LORA_IMAGE:$tag" ;;
    cancel) exit 0 ;;
    *) err 'Допустимо: build/pull/cancel'; return 2 ;;
  esac
}
ensure_secret() {
  local name="$1" value
  if [[ -s "$SETTINGS/$name" ]]; then return 0; fi
  if command -v openssl >/dev/null 2>&1; then
    value="$(openssl rand -hex 32)"
  elif command -v python3 >/dev/null 2>&1; then
    value="$(python3 -c 'import secrets; print(secrets.token_hex(32))')"
  else
    err 'Для генерации секретных ключей необходим openssl или python3'; return 1
  fi
  save_setting "$name" "$value"
}
exists_container() { "$ENGINE" container inspect "$1" >/dev/null 2>&1; }
remove_container() {
  if exists_container "$1"; then
    note "Удаление прежнего контейнера: $1 (данные в volumes сохраняются)"
    "$ENGINE" rm -f "$1" >/dev/null
  fi
}
prepare_storage() {
  "$ENGINE" network inspect "$NETWORK" >/dev/null 2>&1 || "$ENGINE" network create "$NETWORK" >/dev/null
  if [[ "$WEBUI_ENABLED" == yes ]]; then
    "$ENGINE" volume inspect "$WEBUI_VOLUME" >/dev/null 2>&1 || "$ENGINE" volume create "$WEBUI_VOLUME" >/dev/null
  fi
  "$ENGINE" volume inspect "$CODEX_VOLUME" >/dev/null 2>&1 || "$ENGINE" volume create "$CODEX_VOLUME" >/dev/null
  if [[ "$PI_ENABLED" == yes ]]; then
    "$ENGINE" volume inspect "$PI_VOLUME" >/dev/null 2>&1 || "$ENGINE" volume create "$PI_VOLUME" >/dev/null
  fi
  if [[ "$MACHINIST_ENABLED" == yes ]]; then
    "$ENGINE" volume inspect "$MACHINIST_VOLUME" >/dev/null 2>&1 || "$ENGINE" volume create "$MACHINIST_VOLUME" >/dev/null
  fi
  if [[ "$SEARCH_ENABLED" == yes ]]; then
    "$ENGINE" volume inspect "$SEARXNG_CACHE_VOLUME" >/dev/null 2>&1 || "$ENGINE" volume create "$SEARXNG_CACHE_VOLUME" >/dev/null
  fi
}
run_ollama() {
  local gpu_args=() pi_model_args=()
  case "$GPU" in
    cpu) ;;
    nvidia)
      if [[ "$ENGINE" == docker ]]; then gpu_args=(--gpus all)
      else gpu_args=(--device nvidia.com/gpu=all); fi
      ;;
    mac-vulkan)
      gpu_args=(--device /dev/dri:/dev/dri -e OLLAMA_VULKAN=1)
      ;;
    *) err 'Недопустимый GPU'; return 2 ;;
  esac
  if [[ "$PI_ENABLED" == yes && "$MODEL_ID" == inkling-2-mini-q4 ]]; then
    local image_id
    image_id="$("$ENGINE" image inspect --format '{{.Id}}' "$MODEL_IMAGE")"
    image_id="${image_id#sha256:}"
    PI_MODELS_VOLUME="aiu7_pi_inkling_models_${image_id:0:12}"
    pi_model_args=(-v "$PI_MODELS_VOLUME:/opt/ollama/models")
  fi
  "$ENGINE" run -d \
    --name "$OLLAMA_NAME" \
    --network "$NETWORK" --network-alias ollama \
    --restart unless-stopped \
    --label ai-universal-7=true \
    -p "127.0.0.1:${OLLAMA_PORT}:11434" \
    -e OLLAMA_HOST=0.0.0.0:11434 \
    -e OLLAMA_MODELS=/opt/ollama/models \
    -e OLLAMA_MAX_LOADED_MODELS=1 \
    -e OLLAMA_NUM_PARALLEL=1 \
    -e "OLLAMA_CONTEXT_LENGTH=$OLLAMA_CONTEXT_LENGTH" \
    --health-cmd 'ollama list >/dev/null 2>&1 || exit 1' \
    --health-interval 20s \
    ${gpu_args[@]+"${gpu_args[@]}"} ${pi_model_args[@]+"${pi_model_args[@]}"} "$MODEL_IMAGE" >/dev/null
}
run_pi_lora() {
  [[ "$PI_ENABLED" == yes && "$MODEL_ID" == inkling-2-mini-q4 ]] || return 0
  local tag=latest layers=0 gpu_args=()
  case "$GPU" in
    nvidia)
      tag=nvidia; layers=999
      if [[ "$ENGINE" == docker ]]; then gpu_args=(--gpus all)
      else gpu_args=(--device nvidia.com/gpu=all); fi ;;
    mac-vulkan) tag=mac-vulkan; layers=999; gpu_args=(--device /dev/dri:/dev/dri) ;;
  esac
  "$ENGINE" run -d --name "$PI_LORA_NAME" --network "$NETWORK" \
    --restart unless-stopped --label ai-universal-7=true \
    -e "AIU_GPU_LAYERS=$layers" -v "$PI_MODELS_VOLUME:/models:ro" \
    ${gpu_args[@]+"${gpu_args[@]}"} "$PI_LORA_IMAGE:$tag" >/dev/null
}
run_pi() {
  "$ENGINE" run -d --name "$PI_NAME" --network "$NETWORK" \
    --restart unless-stopped --label ai-universal-7=true --workdir /workspace \
    -v "$PI_VOLUME:/home/node/.pi" \
    --mount "type=bind,source=${WORKSPACE},target=/workspace" \
    "$PI_IMAGE" >/dev/null
}
wait_pi_lora() {
  [[ "$PI_ENABLED" == yes && "$MODEL_ID" == inkling-2-mini-q4 ]] || return 0
  local n running
  for ((n=1; n<=300; n++)); do
    running="$("$ENGINE" inspect --format '{{.State.Running}}' "$PI_LORA_NAME" 2>/dev/null || true)"
    if [[ "$running" != true ]]; then
      err 'Контейнер PI LoRA завершился. Последние логи:'
      "$ENGINE" logs --tail 60 "$PI_LORA_NAME" >&2 || true
      return 1
    fi
    if "$ENGINE" exec "$PI_NAME" node -e \
      'fetch("http://aiu7_pi_lora:8080/health", {signal: AbortSignal.timeout(1500)}).then(r => process.exit(r.ok ? 0 : 1)).catch(() => process.exit(1))' \
      >/dev/null 2>&1; then return 0; fi
    sleep 2
  done
  err 'Сервер PI LoRA не стал доступен. Проверь ./run.sh --logs pi-lora'
  return 1
}
wait_ollama() {
  local n
  for ((n=1; n<=90; n++)); do
    if "$ENGINE" exec "$OLLAMA_NAME" ollama list >/dev/null 2>&1; then return 0; fi
    sleep 2
  done
  err 'Ollama не стала доступной за время проверки. Последние логи:'
  "$ENGINE" logs --tail 60 "$OLLAMA_NAME" >&2 || true
  return 1
}
run_embeddings() {
  "$ENGINE" run -d \
    --name "$EMBEDDINGS_NAME" \
    --network "$NETWORK" \
    --restart unless-stopped \
    --label ai-universal-7=true \
    -e OLLAMA_HOST=0.0.0.0:11434 \
    -e OLLAMA_MODELS=/opt/ollama/models \
    -e OLLAMA_MAX_LOADED_MODELS=1 \
    "$EMBEDDINGS_IMAGE" >/dev/null
}
wait_embeddings() {
  local n
  for ((n=1; n<=90; n++)); do
    if "$ENGINE" exec "$EMBEDDINGS_NAME" ollama show "$EMBEDDINGS_MODEL" >/dev/null 2>&1; then return 0; fi
    sleep 2
  done
  err 'Модель эмбеддингов не стала доступной. Последние логи:'
  "$ENGINE" logs --tail 60 "$EMBEDDINGS_NAME" >&2 || true
  return 1
}
run_webui() {
  local web_search_args=()
  if [[ "$SEARCH_ENABLED" == yes ]]; then
    web_search_args=(
      -e ENABLE_WEB_SEARCH=true
      -e WEB_SEARCH_ENGINE=searxng
      -e "SEARXNG_QUERY_URL=$SEARCH_ENDPOINT"
    )
  fi
  "$ENGINE" run -d \
    --name "$WEBUI_NAME" \
    --network "$NETWORK" \
    --restart unless-stopped \
    --label ai-universal-7=true \
    -p "${HOST_BIND}:${WEB_PORT}:8080" \
    -e OLLAMA_BASE_URL=http://ollama:11434 \
    -e RAG_EMBEDDING_ENGINE=ollama \
    -e RAG_EMBEDDING_MODEL="$EMBEDDINGS_MODEL" \
    -e RAG_OLLAMA_BASE_URL=http://aiu7_embeddings:11434 \
    -e WEBUI_AUTH=true \
    -e ENABLE_TOOL_SERVERS=true \
    -e "WEBUI_SECRET_KEY=$(get_setting webui_secret '')" \
    "${web_search_args[@]}" \
    -v "$WEBUI_VOLUME:/app/backend/data" \
    "$WEBUI_IMAGE" >/dev/null
}
run_browser() {
  "$ENGINE" run -d \
    --name "$BROWSER_NAME" \
    --network "$NETWORK" \
    --restart unless-stopped \
    --label ai-universal-7=true \
    --init \
    --cap-drop ALL \
    --security-opt no-new-privileges \
    --pids-limit 256 \
    --shm-size 512m \
    --entrypoint node \
    "$BROWSER_IMAGE" \
    /app/cli.js \
    --headless --browser chromium --no-sandbox \
    --port 8931 --host 0.0.0.0 \
    --allowed-hosts aiu7_browser >/dev/null
}
run_search() {
  "$ENGINE" run -d \
    --name "$SEARCH_NAME" \
    --network "$NETWORK" \
    --restart unless-stopped \
    --label ai-universal-7=true \
    -e "SEARXNG_SECRET=$(get_setting searxng_secret '')" \
    -v "$ROOT/searxng/settings.yml:/etc/searxng/settings.yml:ro" \
    -v "$SEARXNG_CACHE_VOLUME:/var/cache/searxng" \
    "$SEARXNG_IMAGE" >/dev/null
}
configure_codex_browser() {
  [[ "$CODEX_ENABLED" == yes ]] || return 0
  if [[ "$BROWSER_ENABLED" == yes && "$CODEX_BROWSER" == yes ]]; then
    if "$ENGINE" exec "$CODEX_NAME" codex mcp add playwright --url "$BROWSER_ENDPOINT"; then
      note "Codex MCP подключён: $BROWSER_ENDPOINT"
    else
      err 'Не удалось автоматически подключить Playwright к Codex. См. README.'
    fi
  else
    "$ENGINE" exec "$CODEX_NAME" codex mcp remove playwright >/dev/null 2>&1 || true
  fi
}
run_codex() {
  [[ "$CODEX_ENABLED" == yes ]] || return 0
  "$ENGINE" run -d \
    --name "$CODEX_NAME" \
    --network "$NETWORK" \
    --restart unless-stopped \
    --label ai-universal-7=true \
    --workdir /workspace \
    -e CODEX_HOME=/home/node/.codex \
    -v "$CODEX_VOLUME:/home/node/.codex" \
    --mount "type=bind,source=${WORKSPACE},target=/workspace" \
    "$CODEX_IMAGE" sleep infinity >/dev/null
}
run_machinist() {
  "$ENGINE" run -d --name "$MACHINIST_NAME" --network "$NETWORK" \
    --restart unless-stopped --label ai-universal-7=true \
    -p "127.0.0.1:${MACHINIST_PORT}:7331" \
    -v "$MACHINIST_VOLUME:/data" \
    --mount "type=bind,source=${WORKSPACE},target=/workspace" \
    "$MACHINIST_IMAGE" >/dev/null
}
ensure_machinist_token() {
  local attempt
  for ((attempt=0; attempt<60; attempt++)); do
    if "$ENGINE" exec "$MACHINIST_NAME" test -f /data/.aiu7-initialized >/dev/null 2>&1; then
      "$ENGINE" exec "$MACHINIST_NAME" sh -ec '
        umask 077
        file=/data/.machinist/aiu7-operator.token
        if [ ! -s "$file" ]; then
          name="aiu7-operator-$(cat /proc/sys/kernel/random/uuid)"
          tmp="$file.tmp.$$"
          trap '\''rm -f "$tmp"'\'' EXIT
          machinist token create "$name" > "$tmp"
          mv "$tmp" "$file"
        fi
      '
      return
    fi
    sleep 1
  done
  err 'Machinist не завершил инициализацию; проверь ./run.sh --logs machinist'
  return 1
}
show_machinist_token() {
  load_saved
  exists_container "$MACHINIST_NAME" || { err 'Machinist не запущен. Сначала ./run.sh'; return 1; }
  ensure_machinist_token
  "$ENGINE" exec "$MACHINIST_NAME" cat /data/.machinist/aiu7-operator.token
}
start_stack() {
  ensure_model_image
  ensure_codex_image
  ensure_pi_images
  ensure_machinist_image
  if [[ "$WEBUI_ENABLED" == yes ]]; then
    ensure_webui_image
    ensure_embeddings_image
  fi
  ensure_browser_image
  ensure_search_image
  if [[ "$WEBUI_ENABLED" == yes ]]; then ensure_secret webui_secret; fi
  if [[ "$SEARCH_ENABLED" == yes ]]; then ensure_secret searxng_secret; fi
  prepare_storage
  # Образ Ollama содержит только выбранную модель, никаких model volumes.
  remove_container "$CODEX_NAME"
  remove_container "$PI_NAME"
  remove_container "$PI_LORA_NAME"
  remove_container "$MACHINIST_NAME"
  remove_container "$WEBUI_NAME"
  remove_container "$OLLAMA_NAME"
  remove_container "$EMBEDDINGS_NAME"
  remove_container "$BROWSER_NAME"
  remove_container "$SEARCH_NAME"
  if [[ "$SEARCH_ENABLED" == yes ]]; then
    note 'Запуск отдельного контейнера SearXNG...'
    run_search
  fi
  if [[ "$BROWSER_ENABLED" == yes ]]; then
    note 'Запуск отдельного контейнера Playwright MCP Headless Browser...'
    run_browser
  fi
  note 'Запуск Ollama...'
  run_ollama
  wait_ollama || exit 1
  if [[ "$PI_ENABLED" == yes ]]; then
    if [[ "$MODEL_ID" == inkling-2-mini-q4 ]]; then
      note 'Запуск Inkling с адаптером PI LoRA...'
      run_pi_lora
    fi
    note 'Запуск контейнера PI...'
    run_pi
    wait_pi_lora || return 1
  fi
  if [[ "$WEBUI_ENABLED" == yes ]]; then
    note 'Запуск модели эмбеддингов...'
    run_embeddings
    wait_embeddings || exit 1
    note 'Запуск Open WebUI...'
    run_webui
  fi
  if [[ "$CODEX_ENABLED" == yes ]]; then
    note 'Запуск контейнера Codex...'
    run_codex
    configure_codex_browser
  fi
  if [[ "$MACHINIST_ENABLED" == yes ]]; then
    note 'Запуск Machinist и локального runner...'
    run_machinist
    ensure_machinist_token
  fi
  note 'Готово!'
  if [[ "$WEBUI_ENABLED" == yes ]]; then printf 'WebUI: http://%s:%s\n' "$HOST_BIND" "$WEB_PORT"; fi
  printf 'API Ollama: http://127.0.0.1:%s\n' "$OLLAMA_PORT"
  if [[ "$CODEX_ENABLED" == yes ]]; then printf 'Codex: ./run.sh --codex\n'; fi
  if [[ "$PI_ENABLED" == yes ]]; then printf 'PI: ./run.sh --pi\n'; fi
  if [[ "$MACHINIST_ENABLED" == yes ]]; then
    printf 'Machinist: http://127.0.0.1:%s\nТокен входа в Machinist: ' "$MACHINIST_PORT"
    "$ENGINE" exec "$MACHINIST_NAME" cat /data/.machinist/aiu7-operator.token
    printf 'Показать токен повторно: ./run.sh --machinist-token\n'
  fi
  printf 'Модель: %s\n' "$MODEL_TAG"
  if [[ "$BROWSER_ENABLED" == yes ]]; then
    printf 'MCP Playwright (внутри Docker/Podman-сети): %s\n' "$BROWSER_ENDPOINT"
    if [[ "$WEBUI_ENABLED" == yes ]]; then
      printf 'Для Open WebUI: Admin Settings -> Integrations -> External Tool Servers -> MCP (Streamable HTTP).\n'
    fi
  fi
  if [[ "$SEARCH_ENABLED" == yes ]]; then
    printf 'SearXNG (внутри сети): %s\n' "$SEARCH_ENDPOINT"
  fi
  "$ENGINE" ps --filter label=ai-universal-7=true --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}' || true
}
stop_stack() {
  load_saved
  remove_container "$MACHINIST_NAME"
  remove_container "$PI_NAME"
  remove_container "$PI_LORA_NAME"
  remove_container "$CODEX_NAME"
  remove_container "$WEBUI_NAME"
  remove_container "$OLLAMA_NAME"
  remove_container "$EMBEDDINGS_NAME"
  remove_container "$BROWSER_NAME"
  remove_container "$SEARCH_NAME"
  note 'Контейнеры остановлены и удалены; данные, named volumes и образы сохранены.'
}
status_stack() {
  load_saved
  note "Текущая модель по настройкам: $MODEL_TAG"
  printf 'Контекст Ollama по настройкам: %s токенов\n' "$OLLAMA_CONTEXT_LENGTH"
  "$ENGINE" ps -a --filter label=ai-universal-7=true --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}'
}
interactive_codex() {
  load_saved
  exists_container "$CODEX_NAME" || { err 'Codex не запущен. Сначала ./run.sh'; exit 1; }
  "$ENGINE" exec -it --workdir /workspace "$CODEX_NAME" codex -m "$MODEL_TAG" "$@"
}
interactive_pi() {
  load_saved
  exists_container "$PI_NAME" || { err 'PI не запущен. Сначала ./run.sh'; return 1; }
  local model="$MODEL_TAG" endpoint=http://ollama:11434/v1 context="$OLLAMA_CONTEXT_LENGTH"
  if [[ "$MODEL_ID" == inkling-2-mini-q4 ]]; then
    exists_container "$PI_LORA_NAME" || { err 'Контейнер PI LoRA не запущен'; return 1; }
    model=inkling-pi
    context=32768
    endpoint="http://$PI_LORA_NAME:8080/v1"
  fi
  "$ENGINE" exec -it --workdir /workspace -e "AIU_PI_MODEL=$model" -e "AIU_PI_ENDPOINT=$endpoint" \
    -e "AIU_PI_CONTEXT=$context" "$PI_NAME" node /usr/local/lib/aiu-pi-launch.js "$@"
}
switch_model() {
  local id="${1:-}" index old_id old_tag old_image
  index="$(model_index "$id")" || { err "Модель '$id' не найдена"; return 2; }
  load_saved
  old_id="$MODEL_ID"
  old_tag="$MODEL_TAG"
  old_image="$MODEL_IMAGE"
  MODEL_ID="${IDS[index]}"
  MODEL_TAG="${TAGS[index]}"
  MODEL_IMAGE="${IMAGES[index]}"
  select_model_image
  if [[ "$MODEL_ID" == qwen38-flash-next-coder-iq1-m && "$GPU" == mac-vulkan ]]; then
    err 'Эта модель доступна только для linux/amd64, без Mac Vulkan'; return 1
  fi
  if [[ "$MODEL_ID" == "$old_id" ]]; then
    note "Уже выбрана модель: $MODEL_TAG"; return 0
  fi
  if ! exists_container "$OLLAMA_NAME"; then
    save_setting model "$MODEL_ID"
    note "Сохранена модель $MODEL_TAG. Для запуска: ./run.sh"
    return 0
  fi
  ensure_model_image
  ensure_pi_images
  note "Переключение $old_tag => $MODEL_TAG. Перезапускается только Ollama."
  remove_container "$OLLAMA_NAME"
  remove_container "$PI_LORA_NAME"
  if run_ollama && wait_ollama && run_pi_lora && wait_pi_lora; then
    save_setting model "$MODEL_ID"
    note "Переключено: $MODEL_TAG. Контейнеры WebUI и Codex сохранены."
    return 0
  fi
  err 'Новая Ollama не запустилась. Возвращаем прежнюю модель.'
  remove_container "$PI_LORA_NAME"
  remove_container "$OLLAMA_NAME"
  MODEL_ID="$old_id"
  MODEL_TAG="$old_tag"
  MODEL_IMAGE="$old_image"
  if run_ollama && wait_ollama && run_pi_lora && wait_pi_lora; then
    note "Восстановлена прежняя модель: $old_tag"
  else
    err 'Не удалось восстановить Ollama. Проверь логи через ./run.sh --logs ollama'
  fi
  return 1
}
check_stack() {
  load_saved
  exists_container "$OLLAMA_NAME" || { err 'Ollama ещё не запущена'; return 1; }
  "$ENGINE" exec "$OLLAMA_NAME" ollama list
  "$ENGINE" exec "$OLLAMA_NAME" ollama show "$MODEL_TAG" >/dev/null
  note "Проверено: $MODEL_TAG"
}
show_logs() {
  local component="${1:-ollama}" name
  load_saved
  case "$component" in
    ollama) name="$OLLAMA_NAME" ;;
    embeddings) name="$EMBEDDINGS_NAME" ;;
    webui) name="$WEBUI_NAME" ;;
    codex) name="$CODEX_NAME" ;;
    pi) name="$PI_NAME" ;;
    pi-lora) name="$PI_LORA_NAME" ;;
    machinist) name="$MACHINIST_NAME" ;;
    browser) name="$BROWSER_NAME" ;;
    searxng|search) name="$SEARCH_NAME" ;;
    *) err 'Логи: ollama|embeddings|webui|codex|pi|pi-lora|machinist|browser|searxng'; return 2 ;;
  esac
  "$ENGINE" logs --tail 100 "$name"
}
update_codex_config() {
  load_saved
  exists_container "$CODEX_NAME" || { err 'Контейнер Codex ещё не запущен'; return 1; }
  "$ENGINE" exec --user root "$CODEX_NAME" sh -ec \
    'cp /opt/codex/config.toml /home/node/.codex/config.toml; chown node:node /home/node/.codex/config.toml; chmod 600 /home/node/.codex/config.toml'
  note 'Конфигурация Codex обновлена в постоянном Docker volume.'
}

list_models() {
  local i
  for i in "${!IDS[@]}"; do printf '%-3s %-32s %-58s %s\n' "$((i+1))" "${IDS[i]}" "${TAGS[i]}" "${SIZES[i]}"; done
}
help_text() {
  cat <<'HELP'
./run.sh                          — интерактивный выбор и запуск docker/podman run
./run.sh --list                   — модели и их ID
./run.sh --switch MODEL_ID        — сменить модель, не перезапуская WebUI/Codex
./run.sh --codex [ARGS...]        — открыть Codex с выбранной моделью
./run.sh --pi [ARGS...]           — открыть PI с выбранной моделью
./run.sh --machinist-token        — показать токен входа в Machinist
./run.sh --status                 — состояние контейнеров
./run.sh --check                  — проверить Ollama и активную модель
./run.sh --logs [ollama|embeddings|webui|codex|pi|pi-lora|machinist|browser|searxng] — последние логи
./run.sh --stop                   — остановить контейнеры, сохранив образы и volumes
./build.sh                        — собрать все отдельные образы
./build.sh --model ID             — собрать только выбранную модель
./build.sh --multiarch            — ARM64+AMD64, публикация в Docker Hub
./run.sh --update-codex-config   — обновить config.toml в named volume
./run.sh --help                   — помощь
HELP
}
main() {
  case "${1:-}" in
    ''|--start) choose_parameters; start_stack ;;
    --codex) shift; interactive_codex "$@" ;;
    --pi) shift; interactive_pi "$@" ;;
    --machinist-token) show_machinist_token ;;
    --status) status_stack ;;
    --stop) stop_stack ;;
    --list) list_models ;;
    --switch) shift; switch_model "${1:-}" ;;
    --check) check_stack ;;
    --logs) shift; show_logs "${1:-ollama}" ;;
    --update-codex-config) update_codex_config ;;
    --help|-h) help_text ;;
    *) err "Неизвестный параметр: $1"; help_text; exit 2 ;;
  esac
}
main "$@"
