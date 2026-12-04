---
name: gcloud-amd64-nvidia-ai
description: "Развёртывает и обслуживает Google Cloud Compute Engine Ubuntu 24.04 AMD64 с NVIDIA L4/G2 для Ollama, Codex CLI, Open WebUI, Playwright MCP и SearXNG; устанавливает драйвер NVIDIA, Docker Engine, Git, NVIDIA Container Toolkit, Docker Buildx и помогает собирать multiarch образы для amd64/arm64. Используй при настройке или диагностике GPU VM Google Cloud, docker --gpus all, nvidia-smi, QEMU/binfmt, Buildx и проекта ai-universal-7."
---

# Google Cloud AMD64 + NVIDIA GPU: установка AI-сервера

## Когда использовать

- Пользователь хочет создать **GPU VM Google Cloud** (например, `g2-standard-12`, NVIDIA L4) или подготовить **уже созданную** VM для AI-стека.
- Нужно установить Git, Docker Engine, Buildx, драйвер NVIDIA, NVIDIA Container Toolkit и запустить проект `ai-universal-7` (7 раздельных моделей Ollama, Codex CLI, Open WebUI, Playwright MCP в отдельном контейнере и SearXNG).
- Нужно устранить ошибки `nvidia-smi: command not found`, `nvidia-ctk: command not found`, `docker.service not found`, доступ к `/var/run/docker.sock`, нехватку GPU-квоты/ёмкости зоны, отсутствие `linux/arm64` в Buildx.
- Нужно собрать образы под `linux/amd64` и `linux/arm64` через Docker Buildx и опубликовать их в Docker Hub.

## Значения по умолчанию из проекта пользователя

- GCP project: `ai-20261204-ab1d`
- VM: `ai-gpu-ollama`
- Zone: `europe-west6-b` (Цюрих)
- Type: `g2-standard-12`, 12 vCPU, 48 ГБ RAM, NVIDIA L4 24 ГБ VRAM
- ОС: Ubuntu 24.04 AMD64
- Каталог проекта: `~/ai-universal-7` (иногда `~/ai`; проверить реальный каталог)
- Драйвер уже работал: `595.112.07`; GPU в Docker **уже успешно проверен** командой `sudo docker run --rm --gpus all ubuntu nvidia-smi`.

Это известное на момент создания скилла состояние. **Проверь текущее состояние**, прежде чем менять драйвер или запускать установку. Не выдавай примерный статус за текущее состояние VM.

## Безопасность и согласование

1. Перед `gcloud compute instances create`, значительным изменением платных ресурсов, установкой драйвера с перезагрузкой, `docker run --privileged`, сборкой всех 7 тяжёлых моделей и `docker push` объясни затраты/изменения и запроси подтверждение. Не создавай вторую VM автоматически, если первая существует.
2. **Никогда не удаляй** VM, диски, Docker volumes, образы модели или данные Codex без явного разрешения. Не используй `docker system prune -a --volumes`.
3. Не открывай Ollama `11434`, WebUI `3000`, Browser MCP `8931` и SearXNG публично. Используй `127.0.0.1` + SSH-туннель, кроме случая явно запрошенной защищённой публикации.
4. Не сохраняй credentials/API keys в Dockerfile, Compose, репозитории и skill. `docker login` выполняется интерактивно.
5. Не запускай `apt install nvidia-utils-...` наугад: если модуль ядра уже загружен, пользовательские NVIDIA-библиотеки должны быть совместимой версии; сначала `cat /proc/driver/nvidia/version`, `command -v nvidia-smi`, `/var/lib/nvidia/bin/nvidia-smi`.
6. Группа `docker` даёт root-эквивалентные права. После `usermod -aG docker` нужен новый SSH-сеанс или `newgrp docker`.
7. GPU в G2 включён в тип машины. Не добавляй `--accelerator` к `--machine-type=g2-standard-12`.
8. Для multiarch требуются QEMU и registry push. Указывай, что GPU не нужен во время сборки и что Mac ARM64 через Podman+krunkit не гарантирует GPU-ускорение.
9. Отделяй фактические результаты от ожидаемых; если нет доступа к `gcloud`/SSH, давай команды пользователю, не утверждая успешную установку.

## Пошаговая процедура

### A. Проверить или создать VM с компьютера, где есть `gcloud`

Сначала проверить:

```bash
export PROJECT_ID=ai-20261204-ab1d
export VM=ai-gpu-ollama
export ZONE=europe-west6-b

gcloud auth list
gcloud config set project "$PROJECT_ID"
gcloud compute instances describe "$VM" --project "$PROJECT_ID" --zone "$ZONE" \
  --format='table(name,status,machineType.basename(),zone.basename())'
```

Если VM есть и `RUNNING`, **не пересоздавать**. Подключиться:

```bash
gcloud compute ssh "$VM" --project "$PROJECT_ID" --zone "$ZONE"
```

Если нужно создать новую VM, сначала запустить `bash scripts/provision-vm.sh --project ... --zone ... --name ... --dry-run`, получить подтверждение стоимости и затем выполнить **с явным** `--create`. Скрипт не перебирает зоны и не делает массовые платные попытки.

### B. Установить софт в VM (Ubuntu, SSH)

Скопировать каталог скилла на VM или открыть его в окружении Codex, работающем прямо на VM. Выполнить:

```bash
bash scripts/setup-vm.sh
```

Скрипт: проверяет Ubuntu/AMD64/GPU; устанавливает Git, базовые утилиты, Docker Engine и Buildx из официального репозитория, NVIDIA Container Toolkit из репозитория NVIDIA; конфигурирует Docker runtime; проверяет драйвер; запускает smoke-test GPU через Docker.

**Важно:** существующий рабочий драйвер не трогать. Если драйвера нет, `setup-vm.sh` сообщит об этом и предложит отдельный явно выбранный шаг:

```bash
bash scripts/setup-vm.sh --install-driver
# После завершения установки перезагрузить VM и повторить bash scripts/setup-vm.sh
```

Затем **отключиться от SSH и подключиться заново**, если добавлен пользователь в группу `docker`. Проверить:

```bash
nvidia-smi
docker ps
docker run --rm --gpus all ubuntu nvidia-smi
```

### C. Настроить сборку linux/amd64 + linux/arm64

На VM после проверки работы Docker без sudo:

```bash
bash scripts/setup-buildx.sh
```

Это запускает регистрацию `binfmt` для ARM64 (через привилегированный контейнер) и создаёт/восстанавливает Buildx builder `ai-multi`. Ожидать `linux/arm64` в `docker buildx inspect --bootstrap` и `aarch64` в smoke-test Alpine.

### D. Сборка и запуск проекта `ai-universal-7`

Скилл **не дублирует** Dockerfiles и не переписывает пользовательский проект. Проверить наличие реального каталога с `build.sh`, `run.sh`, `models/catalog.tsv`:

```bash
cd ~/ai-universal-7  # либо ~/ai, если это действительный путь
ls -l build.sh run.sh models/catalog.tsv
```

Тестовая локальная сборка (AMD64) и запуск только после согласования с пользователем:

```bash
./build.sh --model qwen35-9b
./build.sh --services
./run.sh   # выбрать docker, nvidia, qwen35-9b, localhost-порты и каталог Codex
```

При подтверждённой мультиплатформенной публикации:

```bash
docker login --username evgenzt
./build.sh --multiarch     # 7 model images + 4 сервисных образа, --push
```

Контроль:

```bash
docker buildx imagetools inspect evgenzt/ollama-qwen35-9b:latest
./run.sh --status
./run.sh --logs ollama
```

**Не используй Docker Compose**: этот проект использует исключительно `run.sh`/`build.sh` и прямые `docker run`.

### E. Доступ к Open WebUI с Mac

```bash
gcloud compute ssh ai-gpu-ollama \
  --project=ai-20261204-ab1d \
  --zone=europe-west6-b \
  -- -N -L 3001:127.0.0.1:3000
```

Открыть `http://localhost:3001`. Для Codex монтировать каталог исходников с VM, а не каталог Mac: `run.sh` спрашивает путь на хосте контейнеров.

## Результат и диагностика

В конце отчитаться об отдельных фактах: тип VM/зона, драйвер `nvidia-smi`, Docker/Buildx, Toolkit, GPU smoke, поддержка arm64, какой образ собран/загружен и какой контейнер запущен. При ошибках сначала использовать `bash scripts/verify-vm.sh` и `references/TROUBLESHOOTING_RU.md`, а не переустанавливать всё заново.

## Справка

- `references/TROUBLESHOOTING_RU.md`: точные шаги при типичных ошибках, включая опыт проекта.
- `references/SOURCES.md`: официальные руководства Google Cloud, Docker, NVIDIA, Codex.
