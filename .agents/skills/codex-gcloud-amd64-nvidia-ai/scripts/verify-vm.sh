#!/usr/bin/env bash
# Неразрушающая диагностика GPU VM. С --full запускает тестовый docker run.
set -u
FULL=no
if [[ "${1:-}" == --full ]]; then FULL=yes; fi
has_error=no
check() {
  title="$1"; shift
  printf '\n== %s ==\n' "$title"
  if ! "$@"; then printf 'Проверка не прошла: %s\n' "$title" >&2; has_error=yes; fi
}
check 'Система' uname -a
check 'GPU PCI' bash -c "lspci | grep -i nvidia"
check 'Загруженный модуль NVIDIA' bash -c "cat /proc/driver/nvidia/version"
if command -v nvidia-smi >/dev/null 2>&1; then
  check 'NVIDIA SMI' nvidia-smi
elif [[ -x /var/lib/nvidia/bin/nvidia-smi ]]; then
  check 'NVIDIA SMI (Google Cloud)' /var/lib/nvidia/bin/nvidia-smi
else
  echo 'nvidia-smi не найден' >&2; has_error=yes
fi
check 'Git' git --version
check 'Docker Engine' docker version
check 'NVIDIA toolkit' nvidia-ctk --version
check 'Docker Buildx' docker buildx version
check 'Текущие контейнеры' docker ps
if [[ "$FULL" == yes ]]; then
  check 'GPU в Docker' docker run --rm --gpus all ubuntu nvidia-smi
  check 'Buildx platforms' docker buildx inspect --bootstrap
fi
if [[ "$has_error" == yes ]]; then
  echo 'Есть ошибки/отсутствующие компоненты, см. references/TROUBLESHOOTING_RU.md' >&2
  exit 1
fi
echo 'Все выполненные проверки прошли.'
