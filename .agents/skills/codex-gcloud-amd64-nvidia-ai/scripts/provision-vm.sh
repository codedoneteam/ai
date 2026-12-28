#!/usr/bin/env bash
# Выполнять на Mac/Cloud Shell с настроенным gcloud. По умолчанию только DRY RUN.
set -Eeuo pipefail
PROJECT="${PROJECT_ID:-ai-20261204-ab1d}"
ZONE="${ZONE:-europe-west6-b}"
VM="${VM:-ai-gpu-ollama}"
DISK_GB=500
MODE=dry-run

usage() {
  cat <<'HELP'
Создать (или проверить существующую) Google Cloud VM Ubuntu 24.04 AMD64 + NVIDIA L4.
По умолчанию не создаёт ресурсов (dry-run).

bash scripts/provision-vm.sh [--project ID] [--zone ZONE] [--name NAME] [--disk-gb 500] [--dry-run | --create]

--create: может начать тарификацию GPU и диска; требуется ручное подтверждение.
HELP
}
while (($#)); do
  case "$1" in
    --project) PROJECT="${2:?Нужен PROJECT_ID}"; shift 2 ;;
    --zone) ZONE="${2:?Нужна зона}"; shift 2 ;;
    --name) VM="${2:?Нужно имя VM}"; shift 2 ;;
    --disk-gb) DISK_GB="${2:?Нужен размер диска}"; shift 2 ;;
    --create) MODE=create; shift ;;
    --dry-run) MODE=dry-run; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Неизвестный параметр: $1" >&2; usage >&2; exit 2 ;;
  esac
done
[[ "$DISK_GB" =~ ^[0-9]+$ ]] && (( DISK_GB >= 100 )) || { echo 'Диск должен быть >=100 ГБ' >&2; exit 2; }
command -v gcloud >/dev/null || { echo 'Нужен Google Cloud CLI (gcloud)' >&2; exit 1; }

echo "Проект: $PROJECT; VM: $VM; зона: $ZONE; диск: $DISK_GB GB"
if gcloud compute instances describe "$VM" --project="$PROJECT" --zone="$ZONE" --format='value(status)' > /tmp/gcloud-vm-status-$$ 2>/dev/null; then
  status="$(cat /tmp/gcloud-vm-status-$$)"; rm -f /tmp/gcloud-vm-status-$$
  echo "VM уже существует ($status). Новую не создаю."
  exit 0
fi
rm -f /tmp/gcloud-vm-status-$$
cmd=(gcloud compute instances create "$VM" \
  --project="$PROJECT" --zone="$ZONE" \
  --machine-type=g2-standard-12 \
  --image-family=ubuntu-2404-lts-amd64 \
  --image-project=ubuntu-os-cloud \
  --boot-disk-size="${DISK_GB}GB" \
  --boot-disk-type=pd-balanced \
  --maintenance-policy=TERMINATE \
  --restart-on-failure)
printf 'Команда: '; printf '%q ' "${cmd[@]}"; printf '\n'
if [[ "$MODE" == dry-run ]]; then
  echo 'Dry-run. Чтобы создать VM после проверки квот/стоимости, добавь --create.'
  exit 0
fi
[[ -t 0 ]] || { echo 'Создание требует интерактивного подтверждения в терминале.' >&2; exit 2; }
echo 'ВНИМАНИЕ: G2 / L4 тарифицируется с момента создания, SSD тоже платный.'
read -r -p "Введите CREATE, чтобы выполнить команду: " confirm
[[ "$confirm" == CREATE ]] || { echo 'Отменено'; exit 0; }
"${cmd[@]}"
