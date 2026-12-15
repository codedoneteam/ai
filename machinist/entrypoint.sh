#!/usr/bin/env bash
set -Eeuo pipefail
cd /data
mkdir -p /data/gh "$HOME/.config"
if [[ ! -e "$HOME/.config/gh" ]]; then ln -s /data/gh "$HOME/.config/gh"; fi
if gh auth status >/dev/null 2>&1; then export GH_TOKEN="$(gh auth token)"; fi
mkdir -p "$CODEX_HOME"
if [[ ! -f "$CODEX_HOME/config.toml" ]]; then
  cp /opt/machinist/codex.toml "$CODEX_HOME/config.toml"
  chmod 600 "$CODEX_HOME/config.toml"
fi
if [[ ! -f /data/.aiu7-initialized ]]; then
  machinist init /data --login
  sed -i 's/^  listen: 127\.0\.0\.1:7331$/  listen: 0.0.0.0:7331/; s/^  auto_merge: true$/  auto_merge: false/' config.yaml
  sed -i 's/^harness: claude$/harness: codex/; /^model: haiku$/d' factory/agents/*.md
  touch /data/.aiu7-initialized
fi
machinist start --config /data/config.yaml &
server_pid=$!
trap 'kill "$server_pid" "${runner_pid:-$server_pid}" 2>/dev/null || true' EXIT TERM INT
machinist runner start --config /data/runner.yaml &
runner_pid=$!
wait -n "$server_pid" "$runner_pid"
