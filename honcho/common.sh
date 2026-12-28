source "$ROOT/images.sh"

honcho_local_engine() {
  local endpoint
  if [[ "$ENGINE" == docker ]]; then
    endpoint="${DOCKER_HOST:-}"
    if [[ -z "$endpoint" || -n "${DOCKER_CONTEXT:-}" ]]; then
      endpoint="$(docker context inspect --format '{{.Endpoints.docker.Host}}')" || return 1
      [[ -n "$endpoint" ]] || { echo 'Не удалось определить подключение Docker' >&2; return 1; }
    fi
  else
    endpoint="${CONTAINER_HOST:-}"
    if [[ -n "${CONTAINER_CONNECTION:-}" ]]; then
      endpoint="$(podman system connection list --format '{{.Name}} {{.URI}}' | awk -v name="$CONTAINER_CONNECTION" '$1 == name {print $2}')"
      [[ -n "$endpoint" ]] || { echo 'Не удалось определить подключение Podman' >&2; return 1; }
    elif [[ -z "$endpoint" && "$(uname -s)" == Darwin ]]; then
      endpoint="$(podman system connection list --format '{{if .Default}}{{.URI}}{{end}}' | tr -d '\n')"
      [[ -n "$endpoint" ]] || { echo 'Не удалось определить подключение Podman' >&2; return 1; }
    fi
  fi
  case "$endpoint" in
    ''|unix://*|npipe://*|ssh://*@127.0.0.1:*|ssh://*@localhost:*|tcp://127.0.0.1:*|tcp://localhost:*) ;;
    *) echo 'Для Honcho выбери локальный Docker или Podman.' >&2; return 1 ;;
  esac
}
