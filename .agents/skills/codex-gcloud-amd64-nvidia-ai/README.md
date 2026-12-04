# Codex Skill — Google Cloud AMD64 + NVIDIA GPU

Скилл для Codex: создать или подготовить **Ubuntu 24.04 AMD64 VM** с NVIDIA L4 на Google Cloud, установить **Docker, Git, Buildx, NVIDIA Container Toolkit**, проверить GPU и развернуть наш стек **7× Ollama + Codex + Open WebUI + Playwright MCP + SearXNG**.

## Установить скилл для Codex на Mac/VM

Из папки, в которую распакован ZIP:

```bash
mkdir -p ~/.agents/skills
cp -R codex-gcloud-amd64-nvidia-ai ~/.agents/skills/
```

Для одного Git-проекта вместо этого: `mkdir -p .agents/skills && cp -R codex-gcloud-amd64-nvidia-ai .agents/skills/`.

После перезапуска Codex: попроси **«Используй скилл gcloud-amd64-nvidia-ai, чтобы подготовить мою VM ai-gpu-ollama с NVIDIA GPU»**.

## Команды

На Mac (настроен `gcloud`):

```bash
bash codex-gcloud-amd64-nvidia-ai/scripts/bootstrap-existing-vm.sh
```

Команда копирует скилл на **существующую** `ai-gpu-ollama` (`europe-west6-b`), но не запускает установку. Для установки с подтверждением — `--setup`.

На Ubuntu VM после передачи скилла:

```bash
bash ~/codex-gcloud-amd64-nvidia-ai/scripts/setup-vm.sh
```

На VM после выхода и повторного SSH-подключения:

```bash
bash ~/codex-gcloud-amd64-nvidia-ai/scripts/verify-vm.sh --full
bash ~/codex-gcloud-amd64-nvidia-ai/scripts/setup-buildx.sh
```

Уже собранный пользовательский проект остаётся **отдельным** каталогом `~/ai-universal-7` (или `~/ai`) со своими `run.sh` и `build.sh`. Скилл не копирует модели и не хранит секретов.

## Примечания

- Готовый драйвер `595.112.07` не заменяем. Драйвер ставится только при отсутствии и с явным `--install-driver`; затем нужна перезагрузка.
- Скрипт `provision-vm.sh` только показывает команду по умолчанию; реальное создание требует `--create` и подтверждения расходов.
- Не использует Docker Compose. GPU должен проверяться с `docker run --rm --gpus all ubuntu nvidia-smi`.
- Сборка всех моделей и публикация в Docker Hub производятся отдельно после подтверждения: `cd ~/ai-universal-7 && ./build.sh --multiarch`.
