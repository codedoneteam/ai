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
bash codex-gcloud-amd64-nvidia-ai/scripts/bootstrap-existing-vm.sh \
  --project gen-lang-client-0316552105 --zone asia-southeast1-b --name ai-gpu-ollama
```

Пример копирует скилл на известную VM в проекте `gen-lang-client-0316552105`, но не запускает установку. Сначала проверь проект, зону и состояние VM: значения могли измениться. Без явных аргументов у скрипта остаются старые значения проекта и зоны. Для установки с интерактивным подтверждением добавь `--setup`.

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

- Работающий драйвер не заменяем. При установке с `--install-driver` установщик может сам перезагрузить VM; проверяй фактические версии и доступность GPU. Пример конфликта ядра 7.0 и драйвера — в `references/TROUBLESHOOTING_RU.md`.
- Скрипт `provision-vm.sh` только показывает команду по умолчанию; реальное создание требует `--create` и подтверждения расходов.
- Не использует Docker Compose. GPU должен проверяться с `docker run --rm --gpus all ubuntu nvidia-smi`.
- Если пользователь разрешил сборку и публикацию, выбирай только требуемые образы; не запускай сборку, когда запрошен только pull. Проверенный AMD64-тег embeddings — `evgenzt/ollama-embeddings:amd64`; архитектуру тегов проверяй заново.
