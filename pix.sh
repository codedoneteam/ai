#!/usr/bin/env bash
# Локальный Pi с моделью Strata на VM Google Cloud.
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT="${PIX_PROJECT:-my-ai-1796836659}"
VM="${PIX_VM:-ai-gpu-ollama}"
ZONE="${PIX_ZONE:-asia-southeast1-b}"
PORT="${PIX_PORT:-0}"
MODEL="${PIX_MODEL:-glimmer-int4-q4_k}"
CONTEXT="${PIX_CONTEXT:-32768}"

for command in gcloud ssh node pi python3; do
  if ! command -v "$command" >/dev/null 2>&1; then
    printf 'Ошибка: команда %s не найдена.\n' "$command" >&2
    exit 1
  fi
done
if [[ ! "$PORT" =~ ^[0-9]{1,5}$ ]] || (( 10#$PORT > 65535 )) || [[ "$PORT" == 0 && -n "${PIX_PORT:-}" ]]; then
  printf 'Ошибка: неверный локальный порт PIX_PORT.\n' >&2
  exit 1
fi
PORT="$(python3 - "$PORT" <<'PY'
import socket, sys
with socket.socket() as sock:
    sock.bind(('127.0.0.1', int(sys.argv[1])))
    print(sock.getsockname()[1])
PY
)" || { printf 'Ошибка: локальный порт недоступен.\n' >&2; exit 1; }

printf 'Получение ключа с VM...\n' >&2
STRATA_API_KEY="$(gcloud compute ssh "$VM" --project="$PROJECT" --zone="$ZONE" \
  --quiet --command='cat ~/ai-universal/.runtime-settings/strata_secret')"
[[ -n "$STRATA_API_KEY" ]] || { printf 'Ошибка: ключ Strata пуст.\n' >&2; exit 1; }
export STRATA_API_KEY

TUNNEL_DIR="$(mktemp -d "${TMPDIR:-/tmp}/pix.XXXXXXXX")"
TUNNEL_SOCKET="$TUNNEL_DIR/ssh.sock"
TUNNEL_PID=''
cleanup() {
  ssh -S "$TUNNEL_SOCKET" -O exit localhost >/dev/null 2>&1 || true
  if [[ -n "$TUNNEL_PID" ]]; then
    kill "$TUNNEL_PID" 2>/dev/null || true
    wait "$TUNNEL_PID" 2>/dev/null || true
  fi
  rm -rf -- "$TUNNEL_DIR"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

printf 'Открытие SSH-туннеля к VM...\n' >&2
gcloud compute ssh "$VM" --project="$PROJECT" --zone="$ZONE" --quiet -- \
  -N -M -S "$TUNNEL_SOCKET" -o ExitOnForwardFailure=yes \
  -L "127.0.0.1:$PORT:127.0.0.1:11434" &
TUNNEL_PID=$!
ready=no
for ((attempt=0; attempt<60; attempt++)); do
  if ! kill -0 "$TUNNEL_PID" 2>/dev/null; then
    printf 'Ошибка: не удалось открыть SSH-туннель.\n' >&2
    exit 1
  fi
  if [[ -S "$TUNNEL_SOCKET" ]] && ssh -S "$TUNNEL_SOCKET" -O check localhost >/dev/null 2>&1; then
    ready=yes
    break
  fi
  sleep 1
done
[[ "$ready" == yes ]] || { printf 'Ошибка: SSH-туннель не открылся за 60 секунд.\n' >&2; exit 1; }

printf 'Запуск локального Pi с моделью %s...\n' "$MODEL" >&2
pi_args=()
if gcloud compute ssh "$VM" --project="$PROJECT" --zone="$ZONE" --quiet \
  --command='docker exec aiu7_codex sh -ec '\''command -v funes >/dev/null && test -n "$FUNES_HOME" && test -w "$FUNES_HOME"'\''' \
  >/dev/null 2>&1; then
  printf 'Подключение Funes на VM через SSH (MCP).\n' >&2
  export PIX_PROJECT="$PROJECT" PIX_VM="$VM" PIX_ZONE="$ZONE"
  pi_args=(--extension "$ROOT/pi/funes-remote.ts")
else
  printf 'Funes на VM недоступен; Pi запустится без него.\n' >&2
fi
AIU_PI_MODEL="$MODEL" AIU_PI_ENDPOINT="http://127.0.0.1:$PORT/v1" \
  AIU_PI_CONTEXT="$CONTEXT" node "$ROOT/pi/launch.js" "${pi_args[@]}" "$@"
