#!/usr/bin/env bash
set -Eeuo pipefail
# Ollama содержит одну модель; определяем её при каждой задаче, в том числе после --switch.
model="$(curl -fsS --max-time 10 http://ollama:11434/api/tags | jq -er 'if (.models | length) == 1 then .models[0].name else error("Ожидается ровно одна модель Ollama") end')"
args=()
while (($#)); do
  case "$1" in
    --model|-m) [[ $# -ge 2 ]] || exit 2; shift 2 ;;
    --model=*) shift ;;
    *) args+=("$1"); shift ;;
  esac
done
exec /usr/local/bin/codex --model "$model" "${args[@]}"
