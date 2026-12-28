#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/honcho/common.sh"
ENGINE="${1:-docker}"
case "$ENGINE" in docker|podman) ;; *) echo 'Движок: docker|podman' >&2; exit 2 ;; esac
honcho_local_engine
PUSH="${2:-no}"
select_service_images "${3:-}"
PLATFORM="linux/$IMAGE_ARCH"
ARCHIVE_SHA256=a24477bb99ad16315a36288591621f8556bc543b953ae5fd041fa22889c652ea
BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/aiu-honcho.XXXXXXXX")"
trap 'rm -rf -- "$BUILD_DIR"' EXIT
cd "$BUILD_DIR"

echo "Загрузка исходников Honcho $HONCHO_VERSION..."
curl -fsSL --retry 4 "https://codeload.github.com/plastic-labs/honcho/tar.gz/refs/tags/v$HONCHO_VERSION" -o honcho.tar.gz
if command -v sha256sum >/dev/null 2>&1; then
  echo "$ARCHIVE_SHA256  honcho.tar.gz" | sha256sum -c -
else
  echo "$ARCHIVE_SHA256  honcho.tar.gz" | shasum -a 256 -c -
fi
tar -xzf honcho.tar.gz --strip-components=1
# Полные имена базовых образов для Podman. Кэш токенизаторов нужен до первого запуска без сети.
sed 's|^FROM python:|FROM docker.io/library/python:|; s/    uv sync/    UV_HTTP_RETRIES=8 UV_CONCURRENT_DOWNLOADS=4 UV_HTTP_TIMEOUT=180 uv sync/' Dockerfile > Dockerfile.local
cat >> Dockerfile.local <<'DOCKER'

ENV TIKTOKEN_CACHE_DIR=/app/tokenizers
RUN python -c "import tiktoken; [tiktoken.get_encoding(n) for n in ('cl100k_base', 'o200k_base')]"
DOCKER
# Для HTTP-сервера не требуется postinstall Cloudflare workerd, который падает в QEMU.
sed 's|^FROM oven/|FROM docker.io/oven/|; s/bun install --frozen-lockfile --production/bun install --frozen-lockfile --production --ignore-scripts/' mcp/Dockerfile > mcp/Dockerfile.local
cat > database/Dockerfile <<'DOCKER'
FROM docker.io/pgvector/pgvector:pg15
COPY init.sql /docker-entrypoint-initdb.d/10-honcho.sql
DOCKER
"$ENGINE" build --platform "$PLATFORM" -t "$HONCHO_DB_IMAGE" database
"$ENGINE" build --platform "$PLATFORM" -t "$HONCHO_MCP_IMAGE" -f mcp/Dockerfile.local mcp
# В Podman Machine системный DNS иногда не отвечает при параллельной загрузке колёс.
args=()
if [[ "$ENGINE" == podman && "$(uname -s)" == Darwin ]]; then
  ip="$(podman machine ssh 'getent ahostsv4 files.pythonhosted.org' 2>/dev/null | awk 'NR==1 {print $1}')" || ip=''
  if [[ "$ip" =~ ^[0-9.]+$ ]]; then args=(--add-host "files.pythonhosted.org:$ip"); fi
fi
"$ENGINE" build --platform "$PLATFORM" ${args[@]+"${args[@]}"} -t "$HONCHO_IMAGE" -f Dockerfile.local .
redis_base=docker.io/library/redis:8.2-alpine
"$ENGINE" pull --platform "$PLATFORM" "$redis_base"
"$ENGINE" tag "$redis_base" "$HONCHO_REDIS_IMAGE"
if [[ "$PUSH" == yes ]]; then
  for image in "$HONCHO_DB_IMAGE" "$HONCHO_REDIS_IMAGE" "$HONCHO_IMAGE" "$HONCHO_MCP_IMAGE"; do
    check_image_name "$image"
    "$ENGINE" push "$image"
  done
fi
