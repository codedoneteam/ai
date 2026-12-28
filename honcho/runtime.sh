# Подключается из run.sh. Модель и эмбеддинги доступны по сети контейнеров.
source "$ROOT/honcho/common.sh"
HONCHO_NAME=aiu7_honcho
HONCHO_WORKER=aiu7_honcho_deriver
HONCHO_DB=aiu7_honcho_db
HONCHO_REDIS=aiu7_honcho_redis
HONCHO_MCP=aiu7_honcho_mcp
HONCHO_MCP_URL="http://$HONCHO_MCP:3000/mcp"
HONCHO_NETWORK=aiu7_honcho_private
HONCHO_PORT=8000
HONCHO_MCP_PORT=8300
HONCHO_DB_PORT=15432

choose_honcho() {
  HONCHO_ENABLED="$(ask 'Запускать локальную память Honcho (yes/no)' "$(get_setting honcho no)")"
  case "$HONCHO_ENABLED" in
    no) return 0 ;;
    yes) honcho_local_engine ;;
    *) err 'Выбери yes или no'; return 2 ;;
  esac
  local answer
  if [[ ! -f "$SETTINGS/honcho_db_path" ]]; then
    printf '%s\n' '  Ранее база Honcho хранилась в томе aiu7_honcho_pgdata. Данные из него автоматически не переносятся.' >&2
  fi
  HONCHO_DB_PATH="$(ask 'Путь к папке базы данных Honcho' "$(get_setting honcho_db_path "$ROOT/honcho-data")")"
  case "$HONCHO_DB_PATH" in
    '~') HONCHO_DB_PATH="$HOME" ;;
    '~/'*) HONCHO_DB_PATH="$HOME/${HONCHO_DB_PATH#\~/}" ;;
    /*) ;;
    *) HONCHO_DB_PATH="$ROOT/$HONCHO_DB_PATH" ;;
  esac
  if [[ "$HONCHO_DB_PATH" == *','* || "$HONCHO_DB_PATH" == *$'\n'* ]]; then
    err 'Путь к базе Honcho не должен содержать запятую или перевод строки'
    return 2
  fi
  if [[ ! -d "$HONCHO_DB_PATH" ]]; then
    answer="$(ask "Папки '$HONCHO_DB_PATH' пока нет. Создать её? (yes/no)" no)"
    [[ "$answer" == yes ]] || { err 'Укажи существующую папку для базы Honcho'; return 2; }
    mkdir -p -- "$HONCHO_DB_PATH"
  fi
  HONCHO_DB_PATH="$(cd -- "$HONCHO_DB_PATH" && pwd -P)"
  if [[ "$HONCHO_DB_PATH" == *','* || "$HONCHO_DB_PATH" == *$'\n'* ]]; then
    err 'Путь к базе Honcho не должен содержать запятую или перевод строки'
    return 2
  fi
  if [[ "$ENGINE" == podman && "$(uname -s)" == Darwin ]]; then
    printf '%s\n' '  Podman machine: папка базы должна быть доступна внутри виртуальной машины.' >&2
  fi
  local port
  for port in "$HONCHO_PORT" "$HONCHO_MCP_PORT" "$HONCHO_DB_PORT"; do
    if [[ "$port" == "$OLLAMA_PORT" || ( "$WEBUI_ENABLED" == yes && "$port" == "$WEB_PORT" ) ]]; then
      err "Порт $port нужен для Honcho. Выбери другой порт для остальных сервисов."
      return 2
    fi
  done
}

honcho_clients() {
  if [[ "$CODEX_ENABLED" == yes && "$PI_ENABLED" == yes ]]; then
    printf 'Codex и PI'
  elif [[ "$CODEX_ENABLED" == yes ]]; then
    printf 'Codex'
  elif [[ "$PI_ENABLED" == yes ]]; then
    printf 'PI'
  else
    printf 'только локальный API и MCP'
  fi
}

ensure_honcho_images() {
  local image
  for image in "$HONCHO_IMAGE" "$HONCHO_DB_IMAGE" "$HONCHO_MCP_IMAGE" "$HONCHO_REDIS_IMAGE"; do
    ensure_image "$image"
  done
  ensure_secret honcho_db_password
  ensure_secret honcho_jwt_secret
}

stop_honcho_clients() {
  remove_container "$HONCHO_MCP"
  remove_container "$HONCHO_WORKER"
  remove_container "$HONCHO_NAME"
}

stop_honcho() {
  stop_honcho_clients
  remove_container "$HONCHO_REDIS"
  remove_container "$HONCHO_DB"
}

wait_honcho_component() {
  local name="$1" attempt
  shift
  for ((attempt=0; attempt<120; attempt++)); do
    if "$ENGINE" exec "$name" "$@" >/dev/null 2>&1; then return 0; fi
    sleep 2
  done
  err "Не удалось дождаться $name. Проверь журнал: $ENGINE logs --tail 50 $name"
  return 1
}

start_honcho_storage() (
  set -Eeuo pipefail
  "$ENGINE" network inspect "$HONCHO_NETWORK" >/dev/null 2>&1 || "$ENGINE" network create --internal "$HONCHO_NETWORK" >/dev/null
  POSTGRES_PASSWORD="$(<"$SETTINGS/honcho_db_password")"
  export POSTGRES_PASSWORD
  "$ENGINE" run --pull=never -d --name "$HONCHO_DB" --network "$HONCHO_NETWORK" \
    -p "127.0.0.1:$HONCHO_DB_PORT:5432" \
    --restart unless-stopped --label ai-universal-7=true -e POSTGRES_PASSWORD \
    -e PGDATA=/var/lib/postgresql/data/pgdata --mount "type=bind,source=$HONCHO_DB_PATH,target=/var/lib/postgresql/data" \
    "$HONCHO_DB_IMAGE" postgres -c max_connections=200 >/dev/null
  "$ENGINE" run --pull=never -d --name "$HONCHO_REDIS" --network "$HONCHO_NETWORK" \
    --restart unless-stopped --label ai-universal-7=true --tmpfs /data \
    "$HONCHO_REDIS_IMAGE" redis-server --save '' --appendonly no >/dev/null
  wait_honcho_component "$HONCHO_DB" pg_isready -h 127.0.0.1 -U postgres
  wait_honcho_component "$HONCHO_REDIS" redis-cli ping
)

start_honcho_clients() (
  [[ "$HONCHO_ENABLED" == yes ]] || return 0
  honcho_local_engine || return 1
  local level llm embedding levels='' common llm_url=http://ollama:11434/v1 llm_key=local
  if [[ "$BACKEND" == strata ]]; then
    llm_url=http://aiu7_strata:8080/v1
    llm_key="$(get_setting strata_secret '')"
  fi
  # Используем совместимый с OpenAI протокол на локальном сервере Ollama.
  printf -v llm '{"transport":"openai","model":"%s","overrides":{"base_url":"%s","provider_params":{"timeout":600}}}' "$MODEL_TAG" "$llm_url"
  printf -v embedding '{"transport":"openai","model":"%s","dimensions_mode":"never","overrides":{"base_url":"http://%s:11434/v1"}}' "$EMBEDDINGS_MODEL" "$EMBEDDINGS_NAME"
  for level in minimal low medium high max; do
    levels="${levels:+$levels,}\"$level\":{\"MODEL_CONFIG\":$llm}"
  done
  AUTH_JWT_SECRET="$(<"$SETTINGS/honcho_jwt_secret")"
  DB_CONNECTION_URI="postgresql+psycopg://postgres:$(<"$SETTINGS/honcho_db_password")@$HONCHO_DB:5432/postgres"
  export AUTH_JWT_SECRET DB_CONNECTION_URI
  common=(--network "$NETWORK" --network "$HONCHO_NETWORK" --restart unless-stopped --label ai-universal-7=true
    -e DB_CONNECTION_URI -e AUTH_USE_AUTH=true -e AUTH_JWT_SECRET
    -e CACHE_ENABLED=true -e "CACHE_URL=redis://$HONCHO_REDIS:6379/0?suppress=true"
    -e TELEMETRY_ENABLED=false -e "LLM_OPENAI_API_KEY=$llm_key"
    -e EMBEDDING_VECTOR_DIMENSIONS=768 -e EMBEDDING_MAX_INPUT_TOKENS=2048
    -e "EMBEDDING_MODEL_CONFIG=$embedding" -e "DERIVER_MODEL_CONFIG=$llm"
    -e "SUMMARY_MODEL_CONFIG=$llm" -e "ORGANIZER_MODEL_CONFIG=$llm"
    -e "DREAM_DEDUCTION_MODEL_CONFIG=$llm" -e "DREAM_INDUCTION_MODEL_CONFIG=$llm"
    -e "DIALECTIC_LEVELS={$levels}")
  "$ENGINE" run --pull=never -d --name "$HONCHO_NAME" "${common[@]}" -p "127.0.0.1:$HONCHO_PORT:8000" \
    "$HONCHO_IMAGE" sh -ec '
      python scripts/provision_db.py
      python scripts/configure_embeddings.py --yes
      exec fastapi run --host 0.0.0.0 --workers 1 src/main.py
    ' >/dev/null || return 1
  wait_honcho_component "$HONCHO_NAME" python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/health',timeout=3)" || return 1
  "$ENGINE" run --pull=never -d --name "$HONCHO_WORKER" "${common[@]}" "$HONCHO_IMAGE" python -m src.deriver >/dev/null || return 1
  "$ENGINE" run --pull=never -d --name "$HONCHO_MCP" --network "$NETWORK" --restart unless-stopped \
    --label ai-universal-7=true -p "127.0.0.1:$HONCHO_MCP_PORT:3000" \
    -e "HONCHO_API_URL=http://$HONCHO_NAME:8000" -e HONCHO_TIMEOUT_MS=600000 "$HONCHO_MCP_IMAGE" >/dev/null || return 1
  wait_honcho_component "$HONCHO_MCP" bun -e "fetch('http://127.0.0.1:3000/health').then(r=>process.exit(r.ok?0:1))"
)

honcho_token() {
  honcho_local_engine || return 1
  exists_container "$HONCHO_NAME" || { err 'Honcho не запущен. Включи его через ./run.sh'; return 1; }
  "$ENGINE" exec "$HONCHO_NAME" python scripts/generate_jwt.py --workspace aiu7 --print-only
}

check_honcho() {
  "$ENGINE" exec "$EMBEDDINGS_NAME" ollama show "$EMBEDDINGS_MODEL" >/dev/null
  "$ENGINE" exec "$HONCHO_DB" pg_isready -U postgres
  "$ENGINE" exec "$HONCHO_REDIS" redis-cli ping
  "$ENGINE" exec "$HONCHO_NAME" python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/health',timeout=5)"
  "$ENGINE" exec "$HONCHO_WORKER" python -c 'import os; os.kill(1, 0)'
  "$ENGINE" exec "$HONCHO_MCP" bun -e "fetch('http://127.0.0.1:3000/health').then(r=>process.exit(r.ok?0:1))"
  note 'Honcho, обработчик памяти, MCP, PostgreSQL и Redis запущены.'
}
