#!/usr/bin/env bash
# Установка Git, Docker Engine+Buildx и NVIDIA Container Toolkit на Ubuntu 24.04 AMD64.
# Повторный запуск поддерживается; существующий рабочий NVIDIA-драйвер не меняется.
set -Eeuo pipefail
INSTALL_DRIVER=no
SKIP_GPU_SMOKE=no

usage() {
  cat <<'HELP'
На Ubuntu 24.04 AMD64 Google Cloud VM:
  bash scripts/setup-vm.sh                 установить Docker/Git/NVIDIA Toolkit; проверить GPU
  bash scripts/setup-vm.sh --install-driver  при отсутствии драйвера установить его через Google Cloud
  bash scripts/setup-vm.sh --skip-gpu-smoke  не запускать контейнерный smoke-test
Запускай от обычного SSH-пользователя с правом sudo, не через sudo bash.
HELP
}
while (($#)); do
  case "$1" in
    --install-driver) INSTALL_DRIVER=yes; shift ;;
    --skip-gpu-smoke) SKIP_GPU_SMOKE=yes; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Неизвестный параметр: $1" >&2; usage >&2; exit 2 ;;
  esac
done
[[ "$(uname -m)" == x86_64 ]] || { echo 'Ожидается Ubuntu Linux AMD64 (x86_64)' >&2; exit 2; }
[[ -f /etc/os-release ]] || { echo 'Не обнаружена /etc/os-release' >&2; exit 2; }
# shellcheck source=/dev/null
. /etc/os-release
[[ "${ID:-}" == ubuntu && "${VERSION_ID:-}" == 24.04 ]] || { echo 'Поддерживается Ubuntu 24.04 AMD64' >&2; exit 2; }
[[ "$(id -u)" != 0 ]] || { echo 'Запусти от обычного пользователя, без sudo bash.' >&2; exit 2; }
command -v sudo >/dev/null || { echo 'Нужен sudo' >&2; exit 1; }
sudo -v

log() { printf '\n== %s ==\n' "$*"; }
log 'Базовые утилиты и Git'
sudo apt-get update
sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y \
  ca-certificates curl gnupg git unzip zip jq pciutils python3 \
  build-essential python3-venv openssh-client

log 'Docker Engine из официального APT-репозитория'
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc
sudo tee /etc/apt/sources.list.d/docker.sources >/dev/null <<DOCKER_REPO
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: ${UBUNTU_CODENAME:-$VERSION_CODENAME}
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: /etc/apt/keyrings/docker.asc
DOCKER_REPO
sudo apt-get update
sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y \
  docker-ce docker-ce-cli containerd.io docker-buildx-plugin
sudo systemctl enable --now docker

log 'NVIDIA Container Toolkit из официального репозитория'
curl -fsSL https://nvidia.github.io/libnvidia-container/gpgkey \
  | sudo gpg --dearmor --yes -o /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg
curl -fsSL https://nvidia.github.io/libnvidia-container/stable/deb/nvidia-container-toolkit.list \
  | sed 's#deb https://#deb [signed-by=/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg] https://#g' \
  | sudo tee /etc/apt/sources.list.d/nvidia-container-toolkit.list >/dev/null
sudo apt-get update
sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y nvidia-container-toolkit
command -v nvidia-ctk >/dev/null || { echo 'Установщик Toolkit завершился, но nvidia-ctk не найден' >&2; exit 1; }
sudo "$(command -v nvidia-ctk)" runtime configure --runtime=docker
sudo systemctl restart docker

log 'Доступ к Docker'
if ! id -nG "$USER" | tr ' ' '\n' | grep -Fxq docker; then
  sudo usermod -aG docker "$USER"
  echo "Пользователь $USER добавлен в группу docker; нужен повторный вход по SSH."
fi

log 'Проверка NVIDIA-драйвера'
command -v lspci >/dev/null && lspci | grep -i nvidia || true
if [[ -f /proc/driver/nvidia/version ]]; then cat /proc/driver/nvidia/version; fi
NVIDIA_SMI=""
if command -v nvidia-smi >/dev/null 2>&1; then
  NVIDIA_SMI="$(command -v nvidia-smi)"
elif [[ -x /var/lib/nvidia/bin/nvidia-smi ]]; then
  NVIDIA_SMI=/var/lib/nvidia/bin/nvidia-smi
fi
if [[ -z "$NVIDIA_SMI" ]]; then
  if [[ "$INSTALL_DRIVER" != yes ]]; then
    echo 'Установлены Docker, Git и Toolkit, но nvidia-smi отсутствует.' >&2
    echo 'Если загружен модуль NVIDIA, не ставь nvidia-utils случайной версии.' >&2
    echo 'Посмотри /proc/driver/nvidia/version и /var/lib/nvidia/bin/nvidia-smi.' >&2
    echo 'Если драйвера действительно нет, повтори: bash scripts/setup-vm.sh --install-driver' >&2
    exit 3
  fi
  if [[ -f /proc/driver/nvidia/version ]]; then
    echo 'Модуль NVIDIA уже загружен, но nvidia-smi не найден. Не устанавливаю второй драйвер.' >&2
    echo 'Проверь пакетный менеджер и версию пользовательских библиотек.' >&2
    exit 4
  fi
  log 'Установка драйвера NVIDIA официальным установщиком Google Cloud'
  tmpdir="$(mktemp -d)"
  trap 'rm -rf "$tmpdir"' EXIT
  curl -fL https://storage.googleapis.com/compute-gpu-installation-us/installer/latest/cuda_installer.pyz \
    -o "$tmpdir/cuda_installer.pyz"
  sudo python3 "$tmpdir/cuda_installer.pyz" install_driver \
    --installation-mode=repo --installation-branch=prod
  echo 'Драйвер установлен/обновлён. Перезагрузи VM и повтори запуск setup-vm.sh.'
  exit 0
fi
"$NVIDIA_SMI"

if [[ "$SKIP_GPU_SMOKE" == no ]]; then
  log 'GPU внутри Docker (sudo, чтобы новая группа docker не требовалась до нового SSH)'
  sudo docker run --rm --gpus all ubuntu nvidia-smi
fi
log 'Итог'
git --version
sudo docker version --format '{{.Server.Version}}'
sudo docker buildx version
printf 'NVIDIA Container Toolkit: '; nvidia-ctk --version
printf '\nГотово. Для docker без sudo переподключись по SSH, затем: docker ps\n'
