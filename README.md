# AI Universal — семь моделей, браузер и Codex

Проект запускается **без Docker Compose**. `run.sh` запускает отдельные контейнеры Ollama, модели эмбеддингов, Open WebUI, Codex, Playwright MCP (headless Chromium) и SearXNG через Docker либо Podman. Каждая модель встроена в **собственный Docker image**.

## Быстрый старт

```bash
chmod +x build.sh run.sh
./build.sh                 # все 12 образов, включая 7 моделей (~79 ГБ весов)
./run.sh                   # интерактивный запуск
```

При запуске `./run.sh` можно выбрать, нужен ли Open WebUI; выбор сохраняется для следующего запуска.

Для Mac M1 с Podman: `./build.sh --engine podman`, затем выбери `podman` в `./run.sh`. Можно собрать только нужную модель: `./build.sh --model qwen35-9b` и `./build.sh --services`.

Для публикации сервисов через `./build.sh --services --multiarch` нужен Docker Buildx и вход в Docker Hub.

## Папка Codex на компьютере

При запуске **`./run.sh`** введи путь к локальному каталогу, например `/Users/username/Projects` на Mac или `/home/username/projects` на Linux. Скрипт спросит подтверждение перед созданием новой папки, сохранит путь в `.runtime-settings/` и смонтирует её в контейнер Codex:

```bash
--mount type=bind,source=/путь/на/компьютере,target=/workspace
```

Изменения Codex в `/workspace` **изменяют реальные файлы в выбранной папке**. Чтобы выбрать другую папку, запусти `./run.sh` повторно. Для Podman на macOS каталог должен быть доступен внутри `podman machine`.

## Управление

```bash
./run.sh --list                   # список семи моделей
./run.sh --switch gpt-oss-20b     # сменить активную модель
./run.sh --codex                 # открыть Codex в /workspace
./run.sh --status                # состояние контейнеров
./run.sh --logs browser          # логи Headless Browser
./run.sh --stop                  # остановить, сохранив данные
```

Headless Browser запускается **отдельным контейнером** `aiu7_browser`; его MCP-адрес внутри сети — `http://aiu7_browser:8931/mcp`. Для Open WebUI добавь его в **Admin Settings → Integrations → External Tool Servers** (MCP / Streamable HTTP). Поиск SearXNG также запускается отдельно. Возможности tool calling зависят от выбранной модели.

Настройки находятся в `.runtime-settings/` (исключены из Git). Данные WebUI и Codex сохраняются в Docker/Podman volumes; модели внутри image, без томов для весов. На Google Cloud см. `GOOGLE_CLOUD_DEPLOY_RU.md`.

## Базы знаний и эмбеддинги

`./build.sh --services` собирает отдельный образ `evgenzt/ollama-embeddings:latest` с моделью `nomic-embed-text`. `./run.sh` запускает его как `aiu7_embeddings` при включённом Open WebUI и задаёт Open WebUI адрес `http://aiu7_embeddings:11434`. Веса включены в образ; внешний API не нужен. Для новой базы WebUI настройки применяются автоматически. Если в существующем volume уже сохранён другой движок эмбеддингов, настройки администратора имеют приоритет: измени их в Admin Settings → Documents → Embedding Model; существующие документы могут потребовать повторной индексации.
