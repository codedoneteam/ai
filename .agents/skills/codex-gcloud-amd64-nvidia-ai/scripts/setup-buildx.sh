#!/usr/bin/env bash
# Настроить Buildx с QEMU/binfmt для multi-platform AMD64+ARM64.
set -Eeuo pipefail
BUILDER="${BUILDER:-ai-multi}"
usage() { echo 'bash scripts/setup-buildx.sh [--builder ai-multi] [--skip-register]'; }
REGISTER=yes
while (($#)); do
  case "$1" in
    --builder) BUILDER="${2:?Нужно имя builder}"; shift 2 ;;
    --skip-register) REGISTER=no; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Неизвестный параметр: $1" >&2; exit 2 ;;
  esac
done
command -v docker >/dev/null || { echo 'Docker не найден' >&2; exit 1; }
docker info >/dev/null || { echo 'Docker socket недоступен. Переподключись по SSH после usermod -aG docker.' >&2; exit 1; }
docker buildx version
if [[ "$REGISTER" == yes ]]; then
  echo 'Регистрация QEMU/binfmt требует временный привилегированный Docker-контейнер.'
  docker run --privileged --rm tonistiigi/binfmt --install arm64
fi
if docker buildx inspect "$BUILDER" >/dev/null 2>&1; then
  docker buildx use "$BUILDER"
else
  docker buildx create --name "$BUILDER" --driver docker-container --use
fi
# Обновление воркера нужно, если QEMU зарегистрирован после первого запуска BuildKit.
docker buildx stop "$BUILDER" >/dev/null || true
docker buildx inspect "$BUILDER" --bootstrap
if ! docker buildx inspect "$BUILDER" | grep -q linux/arm64; then
  echo 'linux/arm64 не найден в Buildx. Проверь binfmt/QEMU.' >&2
  exit 3
fi
arch="$(docker run --rm --platform linux/arm64 alpine uname -m)"
[[ "$arch" == aarch64 ]] || { echo "ARM64-эмуляция не работает (получено: $arch)" >&2; exit 4; }
echo "Buildx $BUILDER: linux/amd64 и linux/arm64 готовы."
