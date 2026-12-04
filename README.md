# AI Universal — семь моделей, браузер и Codex

Проект запускается **без Docker Compose**. `run.sh` запускает отдельные контейнеры Ollama, Open WebUI, Codex, Playwright MCP (headless Chromium) и SearXNG через Docker либо Podman. Каждая модель встроена в **собственный Docker image**.

## Быстрый старт

```bash
chmod +x build.sh run.sh
./build.sh                 # все 11 образов, включая 7 моделей (~79 ГБ весов)
./run.sh                   # интерактивный запуск
```

Для Mac M1 с Podman: `./build.sh --engine podman`, затем выбери `podman` в `./run.sh`. Можно собрать только нужную модель: `./build.sh --model qwen35-9b` и `./build.sh --services`.

Для публикации сервисов через `./build.sh --services --multiarch` нужны Docker Buildx и Skopeo. Skopeo копирует `ghcr.io/open-webui/open-webui:main-slim` в `evgenzt/open-webui:latest` с сохранением исходных манифестов и слоёв. Для записи в Docker Hub выполни `skopeo login docker.io`, если Skopeo не находит сохранённые учётные данные Docker.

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
