# Запуск на Google Cloud VM с Docker, Git и Playwright MCP

Все команды разделены по месту запуска. Пример использует `e2-standard-16` (16 vCPU, 64 ГБ RAM) и 500 ГБ диска. Для запуска на CPU это может быть медленным, но VM без GPU подходит для сборки. Обязательно учитывайте стоимость ресурсов, квоты и объём памяти. [Документация Compute Engine](https://cloud.google.com/sdk/gcloud/reference/compute/instances/create).

## 1. Mac: вход и выбор проекта

```bash
gcloud auth login
export PROJECT_ID='СУЩЕСТВУЮЩИЙ_PROJECT_ID'
export REGION='europe-west4'
export ZONE='europe-west4-b'
export VM='ai-builder'
gcloud config set project "$PROJECT_ID"
gcloud services enable compute.googleapis.com
```

Для нового проекта вместо `export PROJECT_ID=...`:

```bash
export PROJECT_ID="ai-project-$(date +%Y%m%d)-$(openssl rand -hex 2)"
gcloud projects create "$PROJECT_ID" --name='AI Docker Builder'
gcloud billing accounts list
# Подставить существующий Billing Account:
gcloud billing projects link "$PROJECT_ID" --billing-account='BILLING_ACCOUNT_ID'
gcloud config set project "$PROJECT_ID"
gcloud services enable compute.googleapis.com
```

## 2. Mac: сеть и SSH

```bash
gcloud compute networks create ai-build-vpc --subnet-mode=custom
gcloud compute networks subnets create ai-build-subnet \
  --network=ai-build-vpc --region="$REGION" --range=10.30.0.0/24
MY_IP="$(curl -4 -fsS https://api.ipify.org)"
gcloud compute firewall-rules create ai-build-ssh \
  --network=ai-build-vpc --allow=tcp:22 \
  --source-ranges="${MY_IP}/32" --target-tags=ai-build-ssh
```

Порты Open WebUI, Ollama и Playwright наружу не открываем.

## 3. Mac: создание VM через gcloud

```bash
gcloud compute instances create "$VM" \
  --project="$PROJECT_ID" --zone="$ZONE" \
  --machine-type=e2-standard-16 \
  --image-family=ubuntu-2404-lts-amd64 --image-project=ubuntu-os-cloud \
  --boot-disk-size=500GB --boot-disk-type=pd-balanced \
  --network=ai-build-vpc --subnet=ai-build-subnet --tags=ai-build-ssh

gcloud compute ssh "$VM" --project="$PROJECT_ID" --zone="$ZONE"
```

## 4. Ubuntu VM: Docker + Git + Buildx

```bash
sudo apt-get update
sudo apt-get install -y ca-certificates curl git unzip
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc
sudo tee /etc/apt/sources.list.d/docker.sources >/dev/null <<DOCKER_REPO
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: $(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}")
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: /etc/apt/keyrings/docker.asc
DOCKER_REPO
sudo apt-get update
sudo apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin
sudo systemctl enable --now docker
sudo usermod -aG docker "$USER"
```

Завершите SSH-сеанс командой `exit`, войдите повторно с Mac:

```bash
gcloud compute ssh "$VM" --project="$PROJECT_ID" --zone="$ZONE"
```

Теперь на VM:

```bash
docker version
docker buildx version
git --version
free -h
df -h /
```

**Docker Compose не устанавливается и не используется.** Git установлен для исходников и Codex. Участие в группе docker фактически даёт root-уровень прав.

## 5. Mac: передать ZIP-проект на VM

Распакуйте архив `ai-universal-7-browser.zip`, скачанный из ChatGPT, в `~/Downloads/ai-universal-7` (или другую удобную папку). На Mac:

```bash
cd ~/Downloads
unzip ai-universal-7-browser.zip

gcloud compute scp --recurse \
  ~/Downloads/ai-universal-7 "$VM":~/ \
  --project="$PROJECT_ID" --zone="$ZONE"
```

## 6. Подготовка проекта на VM

Передайте проект целиком, включая `images.sh`, `honcho/` и `models/catalog.tsv`. Локальные настройки, секретные ключи из `.runtime-settings/` и рабочую папку с кодом в архив не включайте.

```bash
cd ~/ai-universal-7
chmod +x run.sh
./run.sh --list
```

При первом запуске `run.sh` сам загрузит выбранную модель и нужные сервисы из [docker.io/evgenzt](https://hub.docker.com/u/evgenzt). На VM c процессором x86-64 он выберет образы для AMD64. Для обычного запуска сборка и права на публикацию в реестре не требуются. Порядок сборки и публикации описан в [README.md](README.md#сборка-образов).

## 7. VM: интерактивный запуск

```bash
./run.sh
```

Выберите `docker`, модель, `cpu` (если нет NVIDIA), порт WebUI, Codex, `SearXNG=yes`, `Headless Browser=yes` и `Codex + Playwright MCP=yes`.

```bash
./run.sh --status
./run.sh --logs browser
./run.sh --logs searxng
./run.sh --check
```

Порт браузера **8931 не публикуется** на VM и доступен только контейнерам по `http://aiu7_browser:8931/mcp`.

## 8. Mac: Open WebUI через SSH

```bash
gcloud compute ssh "$VM" --project="$PROJECT_ID" --zone="$ZONE" \
  -- -N -L 3001:127.0.0.1:3000
```

Откройте `http://localhost:3001` в браузере Mac.

В Open WebUI администратор добавляет **External Tool Server → MCP (Streamable HTTP)** URL `http://aiu7_browser:8931/mcp`. Далее инструменты включаются в конкретном чате. Поиск через SearXNG проверяется в **Admin Settings → Web Search**. Автоматический вызов инструментов каждой моделью **не гарантирован**.

## 9. Остановить VM (Mac)

```bash
gcloud compute instances stop "$VM" --project="$PROJECT_ID" --zone="$ZONE"
```

Диск продолжит тарифицироваться. Чтобы удалить VM (после сохранения нужных данных):

```bash
gcloud compute instances delete "$VM" --project="$PROJECT_ID" --zone="$ZONE"
```

См. полный `README.md` для `./run.sh --stop`, переключения моделей, безопасности и настройки Playwright.
