#!/usr/bin/env bash
# Остановка контейнеров стека с сохранением данных.
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if (( $# > 0 )); then
  printf 'Использование: ./stop.sh\n' >&2
  exit 2
fi
exec "$ROOT/run.sh" --stop
