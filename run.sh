#!/usr/bin/env bash
# Интерактивный запуск Ollama, Codex, PI, Honcho и других сервисов через docker/podman run.
# НЕТ вызовов Docker Compose и НЕТ файла .env.
set -Eeuo pipefail

if ! command -v python3 >/dev/null 2>&1; then
  printf '%s\n' 'Python 3 не найден. Устанавливаем Python 3...'
  if [[ "$(uname -s)" == Darwin ]] && command -v brew >/dev/null 2>&1; then
    brew install python
  elif [[ "$(uname -s)" == Linux ]]; then
    install_prefix=()
    if [[ "$(id -u)" != 0 ]]; then
      if ! command -v sudo >/dev/null 2>&1; then
        printf '%s\n' 'Ошибка: для установки Python 3 нужны права администратора и sudo.' >&2
        exit 1
      fi
      install_prefix=(sudo)
    fi
    if command -v apt-get >/dev/null 2>&1; then
      "${install_prefix[@]}" apt-get update
      "${install_prefix[@]}" apt-get install -y python3
    elif command -v dnf >/dev/null 2>&1; then
      "${install_prefix[@]}" dnf install -y python3
    elif command -v yum >/dev/null 2>&1; then
      "${install_prefix[@]}" yum install -y python3
    elif command -v pacman >/dev/null 2>&1; then
      "${install_prefix[@]}" pacman -S --noconfirm python
    elif command -v apk >/dev/null 2>&1; then
      "${install_prefix[@]}" apk add python3
    else
      printf '%s\n' 'Ошибка: не найден поддерживаемый менеджер пакетов для установки Python 3.' >&2
      exit 1
    fi
  else
    printf '%s\n' 'Ошибка: установи Python 3; на macOS для автоматической установки нужен Homebrew.' >&2
    exit 1
  fi
  if ! command -v python3 >/dev/null 2>&1; then
    printf '%s\n' 'Ошибка: после установки команда python3 недоступна в PATH.' >&2
    exit 1
  fi
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CATALOG="$ROOT/models/catalog.tsv"
STRATA_CATALOG="$ROOT/models/strata.tsv"
SETTINGS="$ROOT/.runtime-settings"
NETWORK=aiu7_net
OLLAMA_NAME=aiu7_ollama
STRATA_NAME=aiu7_strata
STRATA_VOLUME=aiu7_strata_data
EMBEDDINGS_NAME=aiu7_embeddings
EMBEDDINGS_MODEL=nomic-embed-text
WEBUI_NAME=aiu7_open_webui
CODEX_NAME=aiu7_codex
BROWSER_NAME=aiu7_browser
SEARCH_NAME=aiu7_searxng
BROWSER_ENDPOINT=http://aiu7_browser:8931/mcp
SEARCH_ENDPOINT='http://aiu7_searxng:8080/search?q=<query>'
SEARXNG_CACHE_VOLUME=aiu7_searxng_cache
WEBUI_VOLUME=aiu7_webui_data
CODEX_VOLUME=aiu7_codex_data
PI_NAME=aiu7_pi
PI_VOLUME=aiu7_pi_data
PI_LORA_NAME=aiu7_pi_lora
PI_MODELS_VOLUME=aiu7_pi_inkling_models

source "$ROOT/honcho/runtime.sh"

mkdir -p "$SETTINGS"
chmod 700 "$SETTINGS"

IDS=(); TAGS=(); IMAGES=(); SIZES=(); FAMILIES=(); BUILDS=()

err() { printf 'Ошибка: %s\n' "$*" >&2; }
note() { printf '\n%s\n' "$*"; }
get_setting() {
  local name="$1" fallback="$2" v=''
  [[ -f "$SETTINGS/$name" ]] && IFS= read -r v < "$SETTINGS/$name" || true
  printf '%s' "${v:-$fallback}"
}
save_setting() { printf '%s\n' "$2" > "$SETTINGS/$1"; chmod 600 "$SETTINGS/$1"; }
load_catalog() {
  local id tag image size family build url digest file draft_url draft_digest draft_file
  IDS=(); TAGS=(); IMAGES=(); SIZES=(); FAMILIES=(); BUILDS=()
  if [[ "$BACKEND" == strata ]]; then
    while IFS='|' read -r id family build image size url digest file draft_url draft_digest draft_file; do
      [[ -n "$id" ]] || continue
      check_image_name "$image"
      IDS+=("$id"); TAGS+=(strata); IMAGES+=("$image"); SIZES+=("$size")
      FAMILIES+=("$family"); BUILDS+=("$build")
    done < "$STRATA_CATALOG"
  else
    while IFS='|' read -r id tag image size; do
      [[ -n "$id" ]] || continue
      check_image_name "$image"
      IDS+=("$id"); TAGS+=("$tag"); IMAGES+=("$image"); SIZES+=("$size")
    done < "$CATALOG"
  fi
}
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
  note "Выберите модель $BACKEND (каждая модель находится в своём Docker image):"
  for n in "${!IDS[@]}"; do printf '  %d) %-51s %s\n' "$((n+1))" "${IDS[n]}" "${SIZES[n]}"; done
  if [[ "$BACKEND" == strata ]]; then selected="$(get_setting strata_model muse-glimmer-1.5-q4)"
  else selected="$(get_setting model qwen35-27b)"; fi
  choice="$(ask 'Номер или ID модели' "$selected")"
  MODEL_INDEX="$(model_index "$choice")" || { err "Модель '$choice' не найдена"; exit 2; }
  MODEL_ID="${IDS[MODEL_INDEX]}"
  MODEL_TAG="${TAGS[MODEL_INDEX]}"
  MODEL_IMAGE="${IMAGES[MODEL_INDEX]}"
}
validate_runtime() {
  case "$1" in docker|podman) ;; *) err 'Движок должен быть docker или podman'; exit 2 ;; esac
  command -v "$1" >/dev/null 2>&1 || { err "Команда '$1' не установлена"; exit 1; }
  select_service_images || { err "Проверь подключение к $1 и архитектуру"; exit 1; }
}
select_model_image() {
  [[ "$BACKEND" != strata ]] || return 0
  if [[ "$GPU" == mac-vulkan ]]; then
    MODEL_IMAGE="${MODEL_IMAGE%:*}:mac-vulkan"
  elif [[ "$MODEL_ID" == muse-glimmer-1.5-q4 && "$GPU" == nvidia ]]; then
    MODEL_IMAGE="${MODEL_IMAGE%:*}:nvidia"
  else
    MODEL_IMAGE="$(model_cpu_image "$MODEL_ID" "$MODEL_IMAGE")"
  fi
}
choose_parameters() {
  local val fallback x
  BACKEND="$(ask 'Сервер моделей (ollama/strata)' "$(get_setting backend ollama)")"
  case "$BACKEND" in ollama|strata) ;; *) err 'Выбери ollama или strata'; exit 2 ;; esac
  load_catalog
  fallback=docker
  command -v docker >/dev/null 2>&1 || fallback=podman
  ENGINE="$(ask 'Движок (docker/podman)' "$(get_setting engine "$fallback")")"
  validate_runtime "$ENGINE"
  choose_model
  if [[ "$BACKEND" == strata ]]; then GPU=nvidia
  else GPU="$(ask 'Режим GPU (cpu/nvidia/mac-vulkan)' "$(get_setting gpu cpu)")"; fi
  case "$GPU" in cpu|nvidia|mac-vulkan) ;; *) err 'Режим: cpu, nvidia или mac-vulkan'; exit 2 ;; esac
  select_model_image
  validate_model_platform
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
      err 'API сервера моделей при этом останется только на 127.0.0.1.'
      val="$(ask 'Подтвердить публикацию Open WebUI (yes/no)' no)"
      [[ "$val" == yes ]] || { note 'Отменено. Рекомендуется 127.0.0.1.'; exit 0; }
    fi
    WEB_PORT="$(ask 'Порт Open WebUI на хосте' "$WEB_PORT")"
    valid_port "$WEB_PORT" || { err 'Порт должен быть числом от 1 до 65535'; exit 2; }
  fi
  OLLAMA_PORT="$(ask 'Порт сервера моделей на хосте' "$(get_setting ollama_port 11434)")"
  valid_port "$OLLAMA_PORT" || { err 'Порт должен быть числом от 1 до 65535'; exit 2; }
  val="$(ask 'Контекстное окно в токенах (например, 16K или 32768)' "$(get_setting ollama_context_length 32768)")"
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
  FUNES_ENABLED=no
  if [[ "$CODEX_ENABLED" == yes || "$PI_ENABLED" == yes ]]; then
    FUNES_ENABLED="$(ask 'Включить память Funes с Multilingual E5 Small (yes/no)' "$(get_setting funes no)")"
    case "$FUNES_ENABLED" in yes|no) ;; *) err 'Выбери yes или no'; exit 2 ;; esac
  fi
  if [[ "$FUNES_ENABLED" == yes ]]; then
    FUNES_DB_PATH="$(ask 'Путь к папке базы данных Funes' "$(get_setting funes_db_path "$ROOT/funes-data")")"
    case "$FUNES_DB_PATH" in
      '~') FUNES_DB_PATH="$HOME" ;;
      '~/'*) FUNES_DB_PATH="$HOME/${FUNES_DB_PATH#\~/}" ;;
      /*) ;;
      *) FUNES_DB_PATH="$ROOT/$FUNES_DB_PATH" ;;
    esac
    if [[ "$FUNES_DB_PATH" == *','* || "$FUNES_DB_PATH" == *$'\n'* ]]; then
      err 'Путь к базе Funes не должен содержать запятую или перевод строки'; exit 2
    fi
    if [[ ! -d "$FUNES_DB_PATH" ]]; then
      val="$(ask "Папки '$FUNES_DB_PATH' пока нет. Создать её? (yes/no)" no)"
      [[ "$val" == yes ]] || { err 'Укажи существующую папку для базы Funes'; exit 2; }
      mkdir -p -m 700 -- "$FUNES_DB_PATH"
    fi
    FUNES_DB_PATH="$(cd -- "$FUNES_DB_PATH" && pwd -P)"
    if [[ "$FUNES_DB_PATH" == *','* || "$FUNES_DB_PATH" == *$'\n'* ]]; then
      err 'Путь к базе Funes не должен содержать запятую или перевод строки'; exit 2
    fi
  fi
  choose_honcho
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
    "$ENGINE" "$MODEL_ID" "$MODEL_IMAGE" "$GPU" "$WEBUI_ENABLED"
  if [[ "$WEBUI_ENABLED" == yes ]]; then printf '  Адрес WebUI: http://%s:%s\n' "$HOST_BIND" "$WEB_PORT"; fi
  printf '  Сервер моделей: %s, http://127.0.0.1:%s\n  Папка с кодом (host -> container): %s -> /workspace (rw)\n  Codex: %s\n  SearXNG: %s\n  Headless Browser: %s\n  Codex + Playwright MCP: %s\n' \
    "$BACKEND" "$OLLAMA_PORT" "$WORKSPACE" "$CODEX_ENABLED" "$SEARCH_ENABLED" "$BROWSER_ENABLED" "$CODEX_BROWSER"
  printf '  Honcho: %s\n' "$HONCHO_ENABLED"
  if [[ "$HONCHO_ENABLED" == yes ]]; then
    printf '  Папка базы Honcho: %s -> /var/lib/postgresql/data\n' "$HONCHO_DB_PATH"
    printf '  Подключение Honcho: %s\n' "$(honcho_clients)"
    printf '  Honcho API: http://127.0.0.1:%s  MCP: http://127.0.0.1:%s/mcp\n' "$HONCHO_PORT" "$HONCHO_MCP_PORT"
  fi
  printf '  PI: %s\n' "$PI_ENABLED"
  printf '  Funes: %s\n' "$FUNES_ENABLED"
  if [[ "$FUNES_ENABLED" == yes ]]; then printf '  Папка базы Funes: %s\n' "$FUNES_DB_PATH"; fi
  printf '  Контекст: %s токенов\n' "$OLLAMA_CONTEXT_LENGTH"
  val="$(ask 'Запустить / обновить контейнеры? (yes/no)' 'yes')"
  [[ "$val" == yes ]] || { note 'Отменено. Контейнеры не изменены.'; exit 0; }
}
save_parameters() {
  save_setting engine "$ENGINE"
  save_setting backend "$BACKEND"
  if [[ "$BACKEND" == strata ]]; then save_setting strata_model "$MODEL_ID"
  else save_setting model "$MODEL_ID"; fi
  save_setting gpu "$GPU"
  save_setting webui "$WEBUI_ENABLED"
  save_setting bind "$HOST_BIND"
  save_setting web_port "$WEB_PORT"
  save_setting ollama_port "$OLLAMA_PORT"
  save_setting ollama_context_length "$OLLAMA_CONTEXT_LENGTH"
  save_setting workspace "$WORKSPACE"
  save_setting codex "$CODEX_ENABLED"
  save_setting pi "$PI_ENABLED"
  save_setting funes "$FUNES_ENABLED"
  if [[ "$FUNES_ENABLED" == yes ]]; then save_setting funes_db_path "$FUNES_DB_PATH"; fi
  save_setting honcho "$HONCHO_ENABLED"
  if [[ "$HONCHO_ENABLED" == yes ]]; then save_setting honcho_db_path "$HONCHO_DB_PATH"; fi
  save_setting search "$SEARCH_ENABLED"
  save_setting browser "$BROWSER_ENABLED"
  save_setting codex_browser "$CODEX_BROWSER"
}
load_saved() {
  BACKEND="$(get_setting backend ollama)"
  case "$BACKEND" in ollama|strata) ;; *) err 'Неизвестный сервер моделей'; return 2 ;; esac
  load_catalog
  ENGINE="$(get_setting engine docker)"
  validate_runtime "$ENGINE"
  if [[ "$BACKEND" == strata ]]; then MODEL_ID="$(get_setting strata_model muse-glimmer-1.5-q4)"
  else MODEL_ID="$(get_setting model qwen35-27b)"; fi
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
  FUNES_ENABLED="$(get_setting funes no)"
  FUNES_DB_PATH="$(get_setting funes_db_path "$ROOT/funes-data")"
  HONCHO_ENABLED="$(get_setting honcho no)"
  HONCHO_DB_PATH="$(get_setting honcho_db_path "$ROOT/honcho-data")"
  SEARCH_ENABLED="$(get_setting search yes)"
  BROWSER_ENABLED="$(get_setting browser yes)"
  CODEX_BROWSER="$(get_setting codex_browser yes)"
}
# Кэшируем ID только после успешной загрузки из Docker Hub. Локальная пересборка
# или замена тега не должна незаметно подменять опубликованный образ.
ensure_image() {
  local image="$1" ref file image_id
  check_image_name "$image" || return 2
  ref="${image##*/}"
  file="$SETTINGS/pulled/$ENGINE-$IMAGE_ARCH-$ref"
  image_id="$("$ENGINE" image inspect --format '{{.Id}}' "$image" 2>/dev/null || true)"
  if [[ -s "$file" && -n "$image_id" && "$(<"$file")" == "$image_id" ]]; then return 0; fi
  note "Загрузка из Docker Hub: $image (linux/$IMAGE_ARCH)"
  "$ENGINE" pull --platform "linux/$IMAGE_ARCH" "$image" || {
    err "Не удалось получить $image из Docker Hub. Запуск отменён."
    return 1
  }
  if [[ "$("$ENGINE" image inspect --format '{{.Os}}/{{.Architecture}}' "$image")" != "linux/$IMAGE_ARCH" ]]; then
    err "Неверная платформа образа $image. Требуется linux/$IMAGE_ARCH."
    return 1
  fi
  image_id="$("$ENGINE" image inspect --format '{{.Id}}' "$image")"
  [[ -n "$image_id" ]] || return 1
  mkdir -p "$SETTINGS/pulled"
  printf '%s\n' "$image_id" > "$file"
}
validate_model_platform() {
  if [[ "$BACKEND" == strata ]]; then
    if [[ "$IMAGE_ARCH" != amd64 || "$GPU" != nvidia ]]; then
      err 'Strata в этом проекте требует Linux/AMD64 и NVIDIA GPU'; return 2
    fi
    return 0
  fi
  if [[ "$MODEL_ID" == qwen38-flash-next-coder-iq1-m && ( "$IMAGE_ARCH" != amd64 || "$GPU" == mac-vulkan ) ]]; then
    err 'Для этой модели требуется linux/amd64 без Mac Vulkan'; return 2
  fi
  if [[ "$GPU" == mac-vulkan && "$IMAGE_ARCH" != arm64 ]]; then
    err 'Для Mac Vulkan требуется linux/arm64'; return 2
  fi
  if [[ "$GPU" == nvidia && "$IMAGE_ARCH" != amd64 ]]; then
    err 'Образы NVIDIA рассчитаны на linux/amd64'; return 2
  fi
}
ensure_model_image() {
  validate_model_platform || return 2
  ensure_image "$MODEL_IMAGE"
}
check_strata_gpu() {
  [[ "$BACKEND" == strata ]] || return 0
  local gpu_args=()
  if [[ "$ENGINE" == docker ]]; then gpu_args=(--gpus all)
  else gpu_args=(--device nvidia.com/gpu=all); fi
  if ! "$ENGINE" run --rm --pull=never "${gpu_args[@]}" --entrypoint nvidia-smi "$MODEL_IMAGE" -L; then
    err 'NVIDIA GPU недоступна контейнеру Strata; текущие сервисы не изменены.'
    return 1
  fi
}
ensure_pi_images() {
  [[ "$PI_ENABLED" == yes ]] || return 0
  ensure_image "$PI_IMAGE" || return 1
  if [[ "$MODEL_ID" == inkling-2-mini-q4 ]]; then
    ensure_image "$PI_LORA_IMAGE:$(pi_lora_tag)"
  fi
}
pi_lora_tag() {
  case "$GPU" in
    cpu) printf '%s' "$IMAGE_ARCH" ;;
    nvidia|mac-vulkan) printf '%s' "$GPU" ;;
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
stop_strata() {
  if exists_container "$STRATA_NAME"; then
    note 'Остановка Strata с сохранением данных...'
    "$ENGINE" stop --time 120 "$STRATA_NAME" >/dev/null
    "$ENGINE" rm "$STRATA_NAME" >/dev/null
  fi
}
remove_model_server() {
  if [[ "$1" == "$STRATA_NAME" ]]; then stop_strata
  else remove_container "$1"; fi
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
  if [[ "$SEARCH_ENABLED" == yes ]]; then
    "$ENGINE" volume inspect "$SEARXNG_CACHE_VOLUME" >/dev/null 2>&1 || "$ENGINE" volume create "$SEARXNG_CACHE_VOLUME" >/dev/null
  fi
}
run_ollama() {
  local gpu_args=() pi_model_args=()
  if [[ "$BACKEND" == strata ]]; then
    if [[ "$ENGINE" == docker ]]; then gpu_args=(--gpus all)
    else gpu_args=(--device nvidia.com/gpu=all); fi
    "$ENGINE" run --pull=never -d --name "$STRATA_NAME" --network "$NETWORK" \
      --restart unless-stopped --label ai-universal-7=true \
      --ulimit memlock=-1:-1 --shm-size 2g --stop-timeout 120 \
      --health-cmd /opt/strata/healthcheck.sh --health-interval 30s \
      --health-timeout 8s --health-start-period 2h --health-retries 3 \
      -p "127.0.0.1:${OLLAMA_PORT}:8080" -v "$STRATA_VOLUME:/data" \
      -e "CONTEXT=$OLLAMA_CONTEXT_LENGTH" -e "API_KEY=$(get_setting strata_secret '')" \
      "${gpu_args[@]}" "$MODEL_IMAGE" >/dev/null
    return
  fi
  case "$GPU" in
    cpu) ;;
    nvidia)
      if [[ "$ENGINE" == docker ]]; then gpu_args=(--gpus all)
      else gpu_args=(--device nvidia.com/gpu=all); fi
      ;;
    mac-vulkan)
      gpu_args=(--device /dev/dri:/dev/dri -e OLLAMA_VULKAN=1)
      if [[ "$MODEL_ID" == muse-glimmer-1.5-q4 ]]; then
        gpu_args+=(-e OLLAMA_LOAD_TIMEOUT=20m)
      fi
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
  "$ENGINE" run --pull=never -d \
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
  local layers=0 gpu_args=()
  case "$GPU" in
    nvidia)
      layers=999
      if [[ "$ENGINE" == docker ]]; then gpu_args=(--gpus all)
      else gpu_args=(--device nvidia.com/gpu=all); fi ;;
    mac-vulkan) layers=999; gpu_args=(--device /dev/dri:/dev/dri) ;;
  esac
  "$ENGINE" run --pull=never -d --name "$PI_LORA_NAME" --network "$NETWORK" \
    --restart unless-stopped --label ai-universal-7=true \
    -e "AIU_GPU_LAYERS=$layers" -v "$PI_MODELS_VOLUME:/models:ro" \
    ${gpu_args[@]+"${gpu_args[@]}"} "$PI_LORA_IMAGE:$(pi_lora_tag)" >/dev/null
}
run_pi() {
  local honcho_mount=() funes_mount=()
  if [[ "$FUNES_ENABLED" == yes ]]; then
    funes_mount=(--mount "type=bind,source=$FUNES_DB_PATH,target=/home/node/.funes" -e FUNES_HOME=/home/node/.funes -e HF_HOME=/home/node/.funes/cache)
  fi
  if [[ "$HONCHO_ENABLED" == yes ]]; then
    honcho_mount=(--mount "type=bind,source=$ROOT/honcho/pi.ts,target=/opt/aiu7-honcho.ts,readonly")
  fi
  "$ENGINE" run --pull=never -d --name "$PI_NAME" --network "$NETWORK" \
    --restart unless-stopped --label ai-universal-7=true --workdir /workspace \
    -v "$PI_VOLUME:/home/node/.pi" \
    --mount "type=bind,source=$ROOT/pi/launch.js,target=/usr/local/lib/aiu-pi-launch.js,readonly" \
    ${honcho_mount[@]+"${honcho_mount[@]}"} \
    ${funes_mount[@]+"${funes_mount[@]}"} \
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
  if [[ "$BACKEND" == strata ]]; then
    for ((n=1; n<=600; n++)); do
      if [[ "$("$ENGINE" inspect --format '{{.State.Health.Status}}' "$STRATA_NAME" 2>/dev/null || true)" == healthy ]]; then return 0; fi
      if [[ "$("$ENGINE" inspect --format '{{.State.Running}}' "$STRATA_NAME" 2>/dev/null || true)" != true ]]; then break; fi
      sleep 2
    done
    err 'Strata не стала доступной. Последние логи:'
    "$ENGINE" logs --tail 60 "$STRATA_NAME" >&2 || true
    return 1
  fi
  for ((n=1; n<=90; n++)); do
    if "$ENGINE" exec "$OLLAMA_NAME" ollama list >/dev/null 2>&1; then return 0; fi
    sleep 2
  done
  err 'Ollama не стала доступной за время проверки. Последние логи:'
  "$ENGINE" logs --tail 60 "$OLLAMA_NAME" >&2 || true
  return 1
}
run_embeddings() {
  "$ENGINE" run --pull=never -d \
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
  local web_search_args=() llm_args=()
  if [[ "$BACKEND" == strata ]]; then
    llm_args=(-e ENABLE_OLLAMA_API=false -e ENABLE_OPENAI_API=true
      -e OPENAI_API_BASE_URL=http://aiu7_strata:8080/v1
      -e "OPENAI_API_KEY=$(get_setting strata_secret '')")
  else
    llm_args=(-e OLLAMA_BASE_URL=http://ollama:11434)
  fi
  if [[ "$SEARCH_ENABLED" == yes ]]; then
    web_search_args=(
      -e ENABLE_WEB_SEARCH=true
      -e WEB_SEARCH_ENGINE=searxng
      -e "SEARXNG_QUERY_URL=$SEARCH_ENDPOINT"
    )
  fi
  "$ENGINE" run --pull=never -d \
    --name "$WEBUI_NAME" \
    --network "$NETWORK" \
    --restart unless-stopped \
    --label ai-universal-7=true \
    -p "${HOST_BIND}:${WEB_PORT}:8080" \
    "${llm_args[@]}" \
    -e RAG_EMBEDDING_ENGINE=ollama \
    -e RAG_EMBEDDING_MODEL="$EMBEDDINGS_MODEL" \
    -e RAG_OLLAMA_BASE_URL=http://aiu7_embeddings:11434 \
    -e WEBUI_AUTH=true \
    -e ENABLE_TOOL_SERVERS=true \
    -e "WEBUI_SECRET_KEY=$(get_setting webui_secret '')" \
    ${web_search_args[@]+"${web_search_args[@]}"} \
    -v "$WEBUI_VOLUME:/app/backend/data" \
    "$WEBUI_IMAGE" >/dev/null
}
run_browser() {
  "$ENGINE" run --pull=never -d \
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
  "$ENGINE" run --pull=never -d \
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
  local honcho_mount=() funes_mount=()
  if [[ "$FUNES_ENABLED" == yes ]]; then
    funes_mount=(--mount "type=bind,source=$FUNES_DB_PATH,target=/home/node/.funes" -e FUNES_HOME=/home/node/.funes -e HF_HOME=/home/node/.funes/cache)
  fi
  if [[ "$HONCHO_ENABLED" == yes ]]; then
    honcho_mount=(--mount "type=bind,source=$ROOT/honcho/codex_hook.py,target=/opt/aiu7-honcho-hook.py,readonly")
  fi
  "$ENGINE" run --pull=never -d \
    --name "$CODEX_NAME" \
    --network "$NETWORK" \
    --restart unless-stopped \
    --label ai-universal-7=true \
    --workdir /workspace \
    -e CODEX_HOME=/home/node/.codex \
    -v "$CODEX_VOLUME:/home/node/.codex" \
    ${honcho_mount[@]+"${honcho_mount[@]}"} \
    ${funes_mount[@]+"${funes_mount[@]}"} \
    --mount "type=bind,source=${WORKSPACE},target=/workspace" \
    "$CODEX_IMAGE" sleep infinity >/dev/null
}
configure_funes() {
  if [[ "$FUNES_ENABLED" != yes ]]; then
    if [[ "$(get_setting funes no)" == yes ]]; then
      if [[ "$CODEX_ENABLED" == yes ]]; then
        "$ENGINE" exec "$CODEX_NAME" codex mcp remove funes >/dev/null 2>&1 || true
        "$ENGINE" exec "$CODEX_NAME" codex plugin remove 'funes@huggingface' >/dev/null 2>&1 || true
        "$ENGINE" exec "$CODEX_NAME" codex plugin marketplace remove huggingface >/dev/null 2>&1 || true
      fi
      if [[ "$PI_ENABLED" == yes ]]; then
        "$ENGINE" exec "$PI_NAME" pi remove /home/node/.funes/agents/pi >/dev/null 2>&1 || true
      fi
    fi
    return 0
  fi
  local name agent first=yes
  for agent in codex pi; do
    if [[ "$agent" == codex ]]; then
      [[ "$CODEX_ENABLED" == yes ]] || continue
      name="$CODEX_NAME"
    else
      [[ "$PI_ENABLED" == yes ]] || continue
      name="$PI_NAME"
    fi
    if [[ "$first" == yes ]]; then
      note 'Инициализация базы Funes с Multilingual E5 Small...'
      "$ENGINE" exec "$name" sh -ec '
        mkdir -p /tmp/funes-empty "$HF_HOME/hub"
        model=models--intfloat--multilingual-e5-small
        if [ ! -e "$HF_HOME/hub/$model" ]; then
          ln -s "/opt/funes-cache/hub/$model" "$HF_HOME/hub/$model"
        fi
        funes index /tmp/funes-empty --multilingual --yes
      ' || {
        err 'Не удалось открыть базу Funes. Проверь права на папку и существующую модель эмбеддингов.'; return 1;
      }
      first=no
    fi
    note "Подключение Funes к $agent..."
    "$ENGINE" exec -e LANG=ru_RU.UTF-8 "$name" sh -c 'printf "yes\n" | funes add "$1"' sh "$agent" || {
      err "Не удалось подключить Funes к $agent"; return 1;
    }
  done
}
check_funes_access() {
  [[ "$FUNES_ENABLED" == yes ]] || return 0
  local image uid images=()
  [[ "$CODEX_ENABLED" != yes ]] || images+=("$CODEX_IMAGE")
  [[ "$PI_ENABLED" != yes ]] || images+=("$PI_IMAGE")
  for image in "${images[@]}"; do
    if "$ENGINE" run --rm --network none --entrypoint sh \
      --mount "type=bind,source=$FUNES_DB_PATH,target=/funes" \
      "$image" -c 'test -w /funes && test -x /funes'; then
      continue
    fi
    uid="$("$ENGINE" run --rm --network none --entrypoint id "$image" -u)" || return 1
    if [[ "$(uname -s)" == Linux && "$ENGINE" == docker ]] && command -v setfacl >/dev/null 2>&1; then
      setfacl -m "u:$uid:rwx" -- "$FUNES_DB_PATH" 2>/dev/null || true
      if "$ENGINE" run --rm --network none --entrypoint sh \
        --mount "type=bind,source=$FUNES_DB_PATH,target=/funes" \
        "$image" -c 'test -w /funes && test -x /funes'; then
        continue
      fi
    fi
    err "Контейнер $image не может записывать в папку Funes: $FUNES_DB_PATH"
    err "Предоставь доступ к папке пользователю контейнера (UID $uid) с учётом сопоставления UID движка и повтори запуск."
    return 1
  done
}
start_stack() {
  ensure_model_image
  check_strata_gpu
  if [[ "$CODEX_ENABLED" == yes ]]; then ensure_image "$CODEX_IMAGE"; fi
  ensure_pi_images
  if [[ "$HONCHO_ENABLED" == yes ]]; then ensure_honcho_images; fi
  if [[ "$WEBUI_ENABLED" == yes ]]; then ensure_image "$WEBUI_IMAGE"; fi
  if [[ "$WEBUI_ENABLED" == yes || "$HONCHO_ENABLED" == yes ]]; then
    ensure_image "$EMBEDDINGS_IMAGE"
  fi
  if [[ "$BROWSER_ENABLED" == yes ]]; then ensure_image "$BROWSER_IMAGE"; fi
  if [[ "$SEARCH_ENABLED" == yes ]]; then ensure_image "$SEARXNG_IMAGE"; fi
  check_funes_access
  if [[ "$WEBUI_ENABLED" == yes ]]; then ensure_secret webui_secret; fi
  if [[ "$SEARCH_ENABLED" == yes ]]; then ensure_secret searxng_secret; fi
  if [[ "$BACKEND" == strata ]]; then ensure_secret strata_secret; fi
  prepare_storage
  # Образ Ollama содержит только выбранную модель, никаких model volumes.
  remove_container "$CODEX_NAME"
  remove_container "$PI_NAME"
  remove_container "$PI_LORA_NAME"
  stop_honcho
  remove_container "$WEBUI_NAME"
  remove_container "$OLLAMA_NAME"
  stop_strata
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
  note "Запуск $BACKEND..."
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
  if [[ "$WEBUI_ENABLED" == yes || "$HONCHO_ENABLED" == yes ]]; then
    note 'Запуск модели эмбеддингов...'
    run_embeddings
    wait_embeddings || exit 1
  fi
  if [[ "$HONCHO_ENABLED" == yes ]]; then
    note 'Запуск локальной памяти Honcho...'
    start_honcho_storage
    start_honcho_clients
    check_honcho
  fi
  if [[ "$WEBUI_ENABLED" == yes ]]; then
    note 'Запуск Open WebUI...'
    run_webui
  fi
  if [[ "$CODEX_ENABLED" == yes ]]; then
    note 'Запуск контейнера Codex...'
    run_codex
    configure_codex_browser
  fi
  configure_funes
  save_parameters
  note 'Готово!'
  if [[ "$HONCHO_ENABLED" == yes ]]; then
    printf 'Подключение Honcho: %s\n' "$(honcho_clients)"
    printf 'Honcho API: http://127.0.0.1:%s  MCP: http://127.0.0.1:%s/mcp\n' "$HONCHO_PORT" "$HONCHO_MCP_PORT"
    printf 'Токен пространства aiu7: ./run.sh --honcho-token\n'
  fi
  if [[ "$WEBUI_ENABLED" == yes ]]; then printf 'WebUI: http://%s:%s\n' "$HOST_BIND" "$WEB_PORT"; fi
  printf 'API %s: http://127.0.0.1:%s\n' "$BACKEND" "$OLLAMA_PORT"
  if [[ "$CODEX_ENABLED" == yes ]]; then printf 'Codex: ./run.sh --codex\n'; fi
  if [[ "$FUNES_ENABLED" == yes && "$CODEX_ENABLED" == yes ]]; then
    printf 'Funes для Codex: при первом запуске проверь и подтверди хуки через /hooks.\n'
  fi
  if [[ "$PI_ENABLED" == yes ]]; then printf 'PI: ./run.sh --pi\n'; fi
  printf 'Модель: %s\n' "$MODEL_ID"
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
  stop_honcho
  remove_container "$PI_NAME"
  remove_container "$PI_LORA_NAME"
  remove_container "$CODEX_NAME"
  remove_container "$WEBUI_NAME"
  remove_container "$OLLAMA_NAME"
  stop_strata
  remove_container "$EMBEDDINGS_NAME"
  remove_container "$BROWSER_NAME"
  remove_container "$SEARCH_NAME"
  note 'Контейнеры остановлены и удалены; данные, named volumes и образы сохранены.'
}
status_stack() {
  load_saved
  note "Текущая модель по настройкам: $MODEL_ID"
  printf 'Сервер: %s; контекст: %s токенов\n' "$BACKEND" "$OLLAMA_CONTEXT_LENGTH"
  if [[ "$FUNES_ENABLED" == yes ]]; then
    printf 'Funes: включён; папка базы: %s\n' "$FUNES_DB_PATH"
  fi
  "$ENGINE" ps -a --filter label=ai-universal-7=true --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}'
}
interactive_codex() {
  load_saved
  exists_container "$CODEX_NAME" || { err 'Codex не запущен. Сначала ./run.sh'; exit 1; }
  local codex_env=() codex_provider=()
  if [[ "$BACKEND" == strata ]]; then
    local STRATA_API_KEY
    STRATA_API_KEY="$(get_setting strata_secret '')"
    export STRATA_API_KEY
    codex_env=(-e STRATA_API_KEY)
    codex_provider=(-c "model_provider='strata'" -c "model_providers.strata.name='Strata'"
      -c "model_providers.strata.base_url='http://aiu7_strata:8080/v1'"
      -c "model_providers.strata.wire_api='responses'" -c "model_providers.strata.env_key='STRATA_API_KEY'")
  fi
  if [[ "$HONCHO_ENABLED" == yes ]]; then
    local HONCHO_API_KEY
    HONCHO_API_KEY="$(honcho_token)"
    export HONCHO_API_KEY
    "$ENGINE" exec -it --workdir /workspace ${codex_env[@]+"${codex_env[@]}"} -e HONCHO_API_KEY -e "AIU_HONCHO_MCP_URL=$HONCHO_MCP_URL" -e "AIU_HONCHO_PROJECT=$WORKSPACE" "$CODEX_NAME" codex -m "$MODEL_TAG" ${codex_provider[@]+"${codex_provider[@]}"} \
      -c "mcp_servers.honcho.url='$HONCHO_MCP_URL'" \
      -c "mcp_servers.honcho.tool_timeout_sec=600" \
      -c "mcp_servers.honcho.bearer_token_env_var='HONCHO_API_KEY'" \
      -c "mcp_servers.honcho.http_headers={X-Honcho-Workspace-ID='aiu7'}" \
      -c "hooks.UserPromptSubmit=[{hooks=[{type='command',command='python3 /opt/aiu7-honcho-hook.py',timeout=60}]}]" \
      -c "hooks.Stop=[{hooks=[{type='command',command='python3 /opt/aiu7-honcho-hook.py',timeout=60}]}]" "$@"
  else
    "$ENGINE" exec -it --workdir /workspace ${codex_env[@]+"${codex_env[@]}"} "$CODEX_NAME" codex -m "$MODEL_TAG" ${codex_provider[@]+"${codex_provider[@]}"} "$@"
  fi
}
interactive_pi() {
  load_saved
  exists_container "$PI_NAME" || { err 'PI не запущен. Сначала ./run.sh'; return 1; }
  local model="$MODEL_TAG" endpoint=http://ollama:11434/v1 context="$OLLAMA_CONTEXT_LENGTH"
  local STRATA_API_KEY=''
  if [[ "$BACKEND" == strata ]]; then
    endpoint=http://aiu7_strata:8080/v1
    STRATA_API_KEY="$(get_setting strata_secret '')"
    export STRATA_API_KEY
  fi
  if [[ "$MODEL_ID" == inkling-2-mini-q4 ]]; then
    exists_container "$PI_LORA_NAME" || { err 'Контейнер PI LoRA не запущен'; return 1; }
    model=inkling-pi
    context=32768
    endpoint="http://$PI_LORA_NAME:8080/v1"
  fi
  local args=(-e "AIU_PI_MODEL=$model" -e "AIU_PI_ENDPOINT=$endpoint" -e "AIU_PI_CONTEXT=$context")
  if [[ "$BACKEND" == strata ]]; then args+=(-e STRATA_API_KEY); fi
  if [[ "$HONCHO_ENABLED" == yes ]]; then
    local HONCHO_API_KEY
    HONCHO_API_KEY="$(honcho_token)"
    export HONCHO_API_KEY
    args+=(-e HONCHO_API_KEY -e "AIU_HONCHO_MCP_URL=$HONCHO_MCP_URL")
    set -- --extension /opt/aiu7-honcho.ts "$@"
  fi
  "$ENGINE" exec -it --workdir /workspace "${args[@]}" "$PI_NAME" node /usr/local/lib/aiu-pi-launch.js "$@"
}
switch_model() {
  local id="${1:-}" index old_id old_tag old_image server_name model_setting
  load_saved
  index="$(model_index "$id")" || { err "Модель '$id' не найдена"; return 2; }
  server_name="$OLLAMA_NAME"; model_setting=model
  if [[ "$BACKEND" == strata ]]; then server_name="$STRATA_NAME"; model_setting=strata_model; fi
  old_id="$MODEL_ID"
  old_tag="$MODEL_TAG"
  old_image="$MODEL_IMAGE"
  MODEL_ID="${IDS[index]}"
  MODEL_TAG="${TAGS[index]}"
  MODEL_IMAGE="${IMAGES[index]}"
  select_model_image
  validate_model_platform
  if [[ "$MODEL_ID" == "$old_id" ]]; then
    note "Уже выбрана модель: $MODEL_TAG"; return 0
  fi
  if ! exists_container "$server_name"; then
    save_setting "$model_setting" "$MODEL_ID"
    note "Сохранена модель $MODEL_TAG. Для запуска: ./run.sh"
    return 0
  fi
  if [[ "$HONCHO_ENABLED" == yes ]]; then
    honcho_local_engine
    ensure_image "$HONCHO_IMAGE"
    ensure_image "$HONCHO_MCP_IMAGE"
  fi
  ensure_image "$MODEL_IMAGE"
  check_strata_gpu
  ensure_pi_images
  note "Переключение $old_tag => $MODEL_TAG."
  if [[ "$HONCHO_ENABLED" == yes ]]; then stop_honcho_clients; fi
  remove_model_server "$server_name"
  remove_container "$PI_LORA_NAME"
  if run_ollama && wait_ollama && run_pi_lora && wait_pi_lora && start_honcho_clients; then
    save_setting "$model_setting" "$MODEL_ID"
    note "Переключено: $MODEL_TAG. Контейнеры WebUI и Codex сохранены."
    return 0
  fi
  err 'Сбой при переключении. Возвращаем прежнюю модель.'
  if [[ "$HONCHO_ENABLED" == yes ]]; then stop_honcho_clients; fi
  remove_container "$PI_LORA_NAME"
  remove_model_server "$server_name"
  MODEL_ID="$old_id"
  MODEL_TAG="$old_tag"
  MODEL_IMAGE="$old_image"
  if ensure_model_image && ensure_pi_images && run_ollama && wait_ollama && run_pi_lora && wait_pi_lora && start_honcho_clients; then
    note "Восстановлена прежняя модель: $old_tag"
  else
    err 'Не удалось восстановить Ollama. Проверь логи через ./run.sh --logs ollama'
  fi
  return 1
}
check_stack() {
  load_saved
  if [[ "$BACKEND" == strata ]]; then
    exists_container "$STRATA_NAME" || { err 'Strata ещё не запущена'; return 1; }
    "$ENGINE" exec "$STRATA_NAME" sh -ec '/opt/strata/terminal/python/bin/python3 -c '\''import json,os,urllib.request; req=urllib.request.Request("http://127.0.0.1:8080/v1/models",headers={"Authorization":"Bearer "+os.environ["API_KEY"]}); data=json.load(urllib.request.urlopen(req,timeout=10)); assert data.get("data"), "Strata не сообщает активную модель"; print(json.dumps(data))'\''' || return 1
    if [[ "$HONCHO_ENABLED" == yes ]]; then check_honcho; fi
    return
  fi
  exists_container "$OLLAMA_NAME" || { err 'Ollama ещё не запущена'; return 1; }
  "$ENGINE" exec "$OLLAMA_NAME" ollama list
  "$ENGINE" exec "$OLLAMA_NAME" ollama show "$MODEL_TAG" >/dev/null
  note "Проверено: $MODEL_TAG"
  if [[ "$HONCHO_ENABLED" == yes ]]; then check_honcho; fi
}
show_logs() {
  local component="${1:-}" name
  load_saved
  component="${component:-$BACKEND}"
  case "$component" in
    ollama) name="$OLLAMA_NAME" ;;
    strata) name="$STRATA_NAME" ;;
    embeddings) name="$EMBEDDINGS_NAME" ;;
    webui) name="$WEBUI_NAME" ;;
    codex) name="$CODEX_NAME" ;;
    pi) name="$PI_NAME" ;;
    pi-lora) name="$PI_LORA_NAME" ;;
    honcho) name="$HONCHO_NAME" ;;
    honcho-db) name="$HONCHO_DB" ;;
    honcho-redis) name="$HONCHO_REDIS" ;;
    honcho-worker) name="$HONCHO_WORKER" ;;
    honcho-mcp) name="$HONCHO_MCP" ;;
    browser) name="$BROWSER_NAME" ;;
    searxng|search) name="$SEARCH_NAME" ;;
    *) err 'Логи: ollama|strata|embeddings|webui|codex|pi|pi-lora|honcho|honcho-worker|honcho-db|honcho-redis|honcho-mcp|browser|searxng'; return 2 ;;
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
  BACKEND=ollama
  load_catalog
  for i in "${!IDS[@]}"; do printf '%-3s %-32s %-58s %s\n' "$((i+1))" "${IDS[i]}" "${TAGS[i]}" "${SIZES[i]}"; done
  BACKEND=strata
  load_catalog
  printf '\n%s\n' 'Strata:'
  for i in "${!IDS[@]}"; do printf '%-3s %-32s %-58s %s\n' "$((i+1))" "${IDS[i]}" "${BUILDS[i]}" "${SIZES[i]}"; done
}
help_text() {
  cat <<'HELP'
./run.sh                          — интерактивный выбор и запуск docker/podman run
./run.sh --list                   — модели и их ID
./run.sh --switch MODEL_ID        — сменить модель, не перезапуская WebUI/Codex
./run.sh --codex [ARGS...]        — открыть Codex с выбранной моделью
./run.sh --pi [ARGS...]           — открыть PI с выбранной моделью
./run.sh --honcho-token           — токен локальной памяти для пространства aiu7
./run.sh --status                 — состояние контейнеров
./run.sh --check                  — проверить сервер, активную модель и включённый Honcho
./run.sh --logs [ollama|strata|embeddings|webui|codex|pi|pi-lora|honcho|honcho-worker|honcho-db|honcho-redis|honcho-mcp|browser|searxng] — последние логи
./run.sh --stop                   — остановить контейнеры, сохранив образы и volumes
./stop.sh                         — остановить те же контейнеры
./build.sh                        — собрать все отдельные образы
./build.sh --honcho               — сборка образов памяти Honcho
./build.sh --model ID             — собрать только выбранную модель
./build.sh --strata-model ID      — собрать модель Strata для Linux/NVIDIA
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
    --honcho-token) load_saved; honcho_token ;;
    --status) status_stack ;;
    --stop) stop_stack ;;
    --list) list_models ;;
    --switch) shift; switch_model "${1:-}" ;;
    --check) check_stack ;;
    --logs) shift; show_logs "${1:-}" ;;
    --update-codex-config) update_codex_config ;;
    --help|-h) help_text ;;
    *) err "Неизвестный параметр: $1"; help_text; exit 2 ;;
  esac
}
main "$@"
