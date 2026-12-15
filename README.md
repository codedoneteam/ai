# AI Universal — модели, браузер и Codex

Проект запускается **без Docker Compose**. `run.sh` запускает отдельные контейнеры Ollama, модели эмбеддингов, Open WebUI, Codex, Playwright MCP (headless Chromium) и SearXNG через Docker либо Podman. Каждая модель встроена в **собственный Docker image**.

## Быстрый старт

```bash
chmod +x build.sh run.sh
./build.sh                 # все образы, включая модели из каталога
./run.sh                   # интерактивный запуск
```

При запуске `./run.sh` можно выбрать, нужен ли Open WebUI; выбор сохраняется для следующего запуска.

Для Mac M1 с Podman: `./build.sh --engine podman`, затем выбери `podman` в `./run.sh`. Можно собрать только нужную модель: `./build.sh --model qwen35-9b` и `./build.sh --services`.

Для публикации сервисов через `./build.sh --services --multiarch` нужен Docker Buildx и вход в Docker Hub.

## Физическая Linux-машина с NVIDIA GPU

1. Перенеси проект на Linux-машину, включая нужные локальные изменения, или клонируй его репозиторий. Убедись, что архитектура машины поддерживается выбранными образами, а GPU и версия драйвера совместимы с [Ollama](https://docs.ollama.com/gpu). Установи драйвер NVIDIA и проверь его на хосте:

   ```bash
   nvidia-smi
   ```

2. Установи Docker Engine **или** Podman и [NVIDIA Container Toolkit](https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/install-guide.html) по инструкции для своего дистрибутива. Проверь, что выбранный движок доступен текущему пользователю: `docker info` или `podman info`.

   Для обычного Docker Engine настрой NVIDIA runtime и перезапусти Docker:

   ```bash
   sudo nvidia-ctk runtime configure --runtime=docker
   sudo systemctl restart docker
   docker run --rm --gpus all ubuntu nvidia-smi
   ```

   Если используется rootless Docker, следуй отдельным указаниям для rootless Docker в инструкции NVIDIA. Для Podman проверь [NVIDIA CDI](https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/cdi-support.html):

   ```bash
   nvidia-ctk cdi list
   podman run --rm --device nvidia.com/gpu=all ubuntu nvidia-smi
   ```

   В списке CDI должно быть устройство `nvidia.com/gpu=all`. На системах с SELinux могут потребоваться дополнительные настройки доступа к GPU и папке с кодом; см. [пример NVIDIA](https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/sample-workload.html).

3. Из каталога проекта запусти скрипт:

   ```bash
   ./run.sh
   ```

   Выбери `docker` или `podman`, модель из списка `./run.sh --list` и режим GPU **`nvidia`**. Укажи путь к папке с кодом и нужные сервисы. Если образ отсутствует, выбери `pull` для скачивания опубликованного образа или `build` для локальной сборки. Образ Machinist при необходимости можно собрать локально; выбор сервисов и остальные вопросы описаны в скрипте.

4. Проверь запуск и фактическое размещение модели. Например, для Robit Obliterated и Docker:

   ```bash
   ./run.sh --status
   ./run.sh --logs ollama
   docker exec aiu7_ollama ollama run robit/qwen4-35b-a3b-obliterated:latest "Ответь коротко: привет"
   docker exec aiu7_ollama ollama ps
   nvidia-smi
   ```

   Для Podman замени `docker exec` на `podman exec`; для другой модели используй её тег из `./run.sh --list`. Проверяй `ollama ps` сразу после запроса: он показывает доли модели на CPU и GPU, пока модель загружена. Видимость GPU в `nvidia-smi` внутри контейнера сама по себе не подтверждает, что модель использует GPU.

Учитывай объём диска, RAM и VRAM: например, набор весов Qwen 4 Q4_K_M занимает около 37 ГБ на диске, а для работы модели дополнительно нужна память под контекст и служебные данные. Если всей модели не хватает VRAM, возможна частичная загрузка на GPU и использование RAM; скорость зависит от оборудования. Не запускай `./build.sh` без параметров, если не нужна сборка всех моделей.

## Папка с кодом на компьютере

При запуске **`./run.sh`** введи путь к локальному каталогу с кодом, например `/Users/username/Projects` на Mac или `/home/username/projects` на Linux. Скрипт спросит подтверждение перед созданием новой папки, сохранит путь в `.runtime-settings/` и смонтирует её в контейнеры Codex и Machinist при их включении:

```bash
--mount type=bind,source=/путь/на/компьютере,target=/workspace
```

Изменения в `/workspace` **изменяют реальные файлы в выбранной папке**. Чтобы выбрать другую папку, запусти `./run.sh` повторно. Для Podman на macOS каталог должен быть доступен внутри `podman machine`.

## Управление

```bash
./run.sh --list                   # список моделей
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

Для эмбеддингов `run.sh` выбирает тег `:amd64` на Linux amd64 и `:latest` на arm64 по архитектуре Docker/Podman. При выборе режима `mac-vulkan` он автоматически загружает тег `:mac-vulkan` выбранной модели, в том числе при `--switch`. Прежние локальные переопределения образа модели для Mac Vulkan больше не используются.

## Machinist

`./build.sh --services` также собирает `evgenzt/machinist:latest`. При запуске `./run.sh` выбери `yes` для Machinist: его интерфейс доступен только на компьютере по адресу `http://127.0.0.1:7331` (порт можно изменить). Сервер и локальный runner работают в отдельном контейнере; состояние и настройки хранятся в volume `aiu7_machinist_data`.

Machinist запускает собственный Codex CLI с конфигурацией Ollama из проекта. Перед каждой задачей он определяет единственную модель в контейнере Ollama, поэтому `./run.sh --switch MODEL_ID` меняет модель и для новых задач Machinist. Выбранная папка с кодом доступна агенту по пути `/workspace` с правом записи. Рабочий каталог стандартной задачи Machinist при этом остаётся временной копией GitHub-репозитория; для работы с выбранной папкой укажи путь `/workspace` в задаче.

При запуске Machinist `run.sh` автоматически создаёт токен оператора, сохраняет его в volume с правами только для владельца и показывает в итоговых параметрах после запуска. Повторный запуск использует и показывает сохранённый токен. Чтобы показать токен отдельно, выполни `./run.sh --machinist-token`. Machinist использует GitHub-репозитории: настрой разрешённые репозитории в интерфейсе или `/data/config.yaml` и выполни `podman exec -it aiu7_machinist gh auth login` (для Docker замени `podman` на `docker`), затем перезапусти стек, чтобы сервер и runner получили токен. У учётной записи должны быть необходимые права на репозиторий. Учётные данные GitHub сохраняются в volume Machinist. Автоматическое слияние в первоначальной конфигурации выключено. Логи: `./run.sh --logs machinist`.
