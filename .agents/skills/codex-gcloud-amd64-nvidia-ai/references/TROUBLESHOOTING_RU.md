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

На Google Cloud `nvidia-smi` иногда расположен в `/var/lib/nvidia/bin/`. Если он там есть, выполни `/var/lib/nvidia/bin/nvidia-smi` и при необходимости добавь путь в `~/.bashrc`. В разных VM ранее использовались разные версии драйвера; устанавливать другую версию без проверки совместимости не следует.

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

Смена зоны не исправляет нулевую **глобальную** квоту. Проверь глобальный `GPUS_ALL_REGIONS` и региональный `NVIDIA_L4_GPUS`; увеличение региональной квоты запрашивай, только если она тоже недостаточна. См. https://cloud.google.com/compute/quotas.

Для проекта `my-linux-vps-12345` в декабре 2026 помог запрос через Cloud Quotas API. При разрешённом развёртывании и нужных правах можно включить API и подать запрос на одну GPU (имя preference должно быть уникальным; перед повторным созданием проверь существующий запрос):

```bash
gcloud services enable cloudquotas.googleapis.com --project="$PROJECT_ID"
gcloud beta quotas preferences create --project="$PROJECT_ID" \
  --service=compute.googleapis.com --quota-id=GPUS-ALL-REGIONS-per-project \
  --preferred-value=1 --preference-id=ai-gpu-all-regions \
  --email="$CONTACT_EMAIL" \
  --justification='Run one G2 VM with one NVIDIA L4 GPU for AI inference.'
gcloud beta quotas preferences describe ai-gpu-all-regions --project="$PROJECT_ID" --format=json
gcloud compute project-info describe --project="$PROJECT_ID" --format=json
gcloud compute regions describe "$REGION" --project="$PROJECT_ID" --format=json
```

Успешное создание preference ещё не означает одобрение: проверь `quotaConfig.grantedValue`, `stateDetail`, `reconciling` и фактическую квоту Compute Engine. Для обращения Google укажи подходящий контакт с правами на управление квотой. В указанном проекте сначала наблюдались `preferredValue=1`, `grantedValue=0`, `reconciling=true`; позже запрос одобрили и действующий лимит стал равен 1.

## `ZONE_RESOURCE_POOL_EXHAUSTED` / `STOCKOUT`

Квота может быть разрешена, но GPU физически нет в данной зоне. Выбрать другую поддерживаемую зону либо позже. Наличие типа `g2-standard-12` в справочнике **не гарантирует** свободный GPU. Не создавать дублирующие VM: проверяй весь проект перед каждой попыткой. В декабре 2026 ресурсов не оказалось в нескольких европейских и американских зонах, а `asia-southeast1-b` сработала; доступность меняется и прошлый успех не является гарантией.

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

## DKMS: драйвер не собирается для ядра

Проверь текущее ядро, пакеты и точную ошибку, а не только наличие `nvidia-smi`:

```bash
uname -r
sudo dpkg --audit
dkms status
sudo tail -100 /var/lib/dkms/nvidia/*/build/make.log
cat /proc/driver/nvidia/version 2>/dev/null || true
```

В декабре 2026 на Ubuntu 24.04 для `7.0.0-1021-gcp` сборка открытого драйвера NVIDIA `620.70.10` завершилась ошибкой `dma_buf_move_notify`: пакеты остались не настроены. На этой конкретной VM помогло установить `linux-image-gcp-lts-24.04` и соответствующие headers, собрать драйвер для `6.8.0-1077-gcp`, выбрать это ядро в GRUB и перезагрузить VM. Затем были удалены конфликтующие метапакет `linux-gcp` и заголовки ядра 7.0, после чего `dpkg --configure -a` восстановил пакеты. Не удаляй рабочее ядро, пользовательские данные или драйвер без необходимости; не применяй эти версии как универсальное исправление. Перед изменением GRUB проверь доступность выбранного ядра и initramfs и предусмотри восстановление доступа. Закрепление конкретной версии GRUB требует сопровождения при обновлениях безопасности; проверь выбор ядра и DKMS после обновлений.

После перезагрузки проверь `uname -r`, `nvidia-smi`, `sudo dpkg --audit`, `dkms status` и GPU внутри Docker. Если установщик Google сообщил о перезагрузке, SSH может временно перестать отвечать; проверь последовательный журнал VM, затем повторно подключись. Не запускай параллельно долгую загрузку образов, пока установщик может перезагрузить систему.

На другой VM 23 декабря 2026 открытый драйвер `620.70.10` успешно собрался для `7.0.0-1022-gcp`; после перезагрузки NVIDIA L4 была видна на хосте и в Docker. Это не отменяет предыдущую ошибку на `7.0.0-1021-gcp`: выбирай решение по журналу конкретной VM. При отложенной перезагрузке временный успешный SSH ещё не означает её завершения; проверь новую загрузку по `uptime` или `boot_id`, затем убедись, что незавершённых перезагрузок больше нет.

## Несовместимая архитектура embeddings

`exec format error` или предупреждение `linux/arm64` на AMD64 означает несовместимость образа, а не неисправность модели. Проверь архитектуру фактически загруженного образа через `docker image inspect` и поддерживаемые платформы опубликованного тега. По состоянию на декабрь 2026 `evgenzt/ollama-embeddings:latest` был ARM64, а `evgenzt/ollama-embeddings:amd64` — создан и проверен для AMD64. Теги изменяемы. При замене не уничтожай предыдущий volume и не перезаписывай настройки WebUI. Проверь модель и `/api/embed` из сети WebUI: успешный ответ на `nomic-embed-text` содержал вектор из 768 чисел. Учти, что на VM `run.sh` может быть изменён относительно репозитория и перезапись скрипта способна вернуть неправильный тег или монтирование.

## Ошибка доступа к VM и WebUI

Используй фактические проект, зону и имя VM. Пример безопасного туннеля:

```bash
gcloud compute ssh "$VM" --project="$PROJECT_ID" --zone="$ZONE" \
  -- -N -L 3001:127.0.0.1:3000
```

Открой `http://localhost:3001`. Не публикуй Ollama, SearXNG и Playwright MCP в сеть Интернет без контроля доступа. Для Codex проверь права записи в разрешённую рабочую папку из контейнера; UID контейнера может отличаться от UID SSH-пользователя.

## Драйвер уже работает, но сервисы ещё не развёрнуты

Проверь проект и ограничения пользователя. Для сценария с готовыми образами используй `docker pull` и явно выбирай `pull` в `run.sh`; дефолтный вариант сценария предлагает сборку. Проверяй архитектуру образов до запуска. Сборку и push запускай только если они разрешены пользователем. Стек использует `run.sh`, отдельные контейнеры и не использует Docker Compose.
