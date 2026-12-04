# Диагностика — Google Cloud NVIDIA L4 / Docker / Buildx

## `nvidia-smi: command not found`, но `lsmod | grep nvidia` работает

Модуль ядра может быть установлен отдельно от пользовательской утилиты. Не ставь случайную версию NVIDIA utils поверх загруженного модуля: версия библиотек должна совпадать.

```bash
lspci | grep -i nvidia
cat /proc/driver/nvidia/version
cat /proc/driver/nvidia/gpus/*/information
command -v nvidia-smi || true
ls -l /var/lib/nvidia/bin/nvidia-smi || true
dpkg -l | grep -E 'nvidia-driver|nvidia-utils' || true
```

На Google Cloud `nvidia-smi` иногда расположен в `/var/lib/nvidia/bin/`. Если он там есть, выполни `/var/lib/nvidia/bin/nvidia-smi` и при необходимости добавь путь в `~/.bashrc`. На VM пользователя ранее загружался NVIDIA Open Kernel Module **595.112.07**; установку другого драйвера без проверки не делать.

## `sudo: nvidia-ctk: command not found`

```bash
command -v nvidia-ctk || true
dpkg -l | grep nvidia-container || true
apt-cache policy nvidia-container-toolkit-base
ls -l /usr/bin/nvidia-ctk || true
```

Если не установлен пакет Toolkit, выполни `bash scripts/setup-vm.sh` (или команды из документации NVIDIA). После этого:

```bash
sudo nvidia-ctk runtime configure --runtime=docker
sudo systemctl restart docker
```

**Если** `sudo docker run --rm --gpus all ubuntu nvidia-smi` уже работает, Toolkit достаточен для проекта — переустанавливать не нужно.

## `Failed to restart docker.service: Unit docker.service not found`

Docker Engine отсутствует (либо установлен только CLI). Проверить:

```bash
command -v docker || true
dpkg -l | grep -E 'docker-ce|docker.io|containerd' || true
systemctl list-unit-files | grep -E 'docker|containerd' || true
```

Затем `bash scripts/setup-vm.sh` (с официальным Docker APT репозиторием).

## `permission denied ... /var/run/docker.sock`

```bash
sudo usermod -aG docker "$USER"
```

**Выйти из SSH и подключиться заново**, затем:

```bash
id -nG
docker ps
```

Не использовать `chmod 666 /var/run/docker.sock`. Группа `docker` даёт root-эквивалентные права.

## Buildx не показывает `linux/arm64`

```bash
bash scripts/setup-buildx.sh
# диагностические команды:
docker buildx inspect --bootstrap
docker run --rm --platform linux/arm64 alpine uname -m
```

Ожидается `aarch64`. QEMU/binfmt на AMD64 должен быть активен. Регистрация binfmt выполняет привилегированный контейнер, требует доверия пользователя.

## `GPUS_ALL_REGIONS` / `gpus_all_regions` = 0

У нового GCP проекта нет глобальной GPU-квоты. Запросить увеличение и региональную NVIDIA L4 квоту; смена зоны не исправляет **глобальную** квоту. См. https://cloud.google.com/compute/quotas.

## `ZONE_RESOURCE_POOL_EXHAUSTED` / `STOCKOUT`

Квота может быть разрешена, но GPU физически нет в данной зоне. Выбрать другую поддерживаемую зону либо позже. Наличие типа `g2-standard-12` в справочнике **не гарантирует** свободный GPU. Не создавать множество VM без подтверждения. Для пользователя успешной была `europe-west6-b`.

## `--gpus all`: `could not select device driver ... gpu`

Проверить `nvidia-smi` на хосте, `nvidia-ctk --version`, `sudo nvidia-ctk runtime configure --runtime=docker`, затем `sudo systemctl restart docker`, `docker info` и `docker run --rm --gpus all ubuntu nvidia-smi`. При несовпадении пользовательских и ядерных библиотек не чинить случайными пакетами.

## `docker buildx build --platform linux/amd64,linux/arm64 --push` и диск

Нужен рабочий Buildx container-driver, binfmt QEMU, авторизация Docker Hub. Для всех 7 моделей — значительный трафик и десятки ГБ весов (порядка ~79 ГБ модельных артефактов только на одну архитектуру без слоёв). Следить за:

```bash
df -h /
docker system df
docker buildx du --builder ai-multi
```

Не удалять `volumes` с данными Open WebUI/Codex. Сборка ARM64 через QEMU на AMD64 может быть существенно медленнее.

## Ошибка доступа к VM и WebUI

SSH на Google Cloud:

```bash
gcloud compute ssh ai-gpu-ollama --project=ai-20261204-ab1d --zone=europe-west6-b
```

WebUI через безопасный туннель с Mac:

```bash
gcloud compute ssh ai-gpu-ollama --project=ai-20261204-ab1d --zone=europe-west6-b \
  -- -N -L 3001:127.0.0.1:3000
```

Не публиковать Ollama, SearXNG, Playwright MCP в сеть Интернет без контроля доступа.

## Драйвер уже работает, но сервисы ещё не развернуты

В текущем проекте:

```bash
cd ~/ai-universal-7   # или ~/ai
./build.sh --model qwen35-9b
./build.sh --services
./run.sh
```

В `run.sh`: Engine `docker`, GPU `nvidia`, модель `qwen35-9b`; Playwright и SearXNG — отдельные контейнеры, Docker Compose не используется.
