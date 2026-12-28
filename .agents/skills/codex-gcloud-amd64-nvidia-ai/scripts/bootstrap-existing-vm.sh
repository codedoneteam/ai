#!/usr/bin/env bash
# С Mac/Cloud Shell: загрузить skill на существующую VM, опционально выполнить setup-vm.sh.
set -Eeuo pipefail
PROJECT="${PROJECT_ID:-ai-20261204-ab1d}"
ZONE="${ZONE:-europe-west6-b}"
VM="${VM:-ai-gpu-ollama}"
APPLY=no

usage() {
  cat <<'HELP'
Использование (с Mac или Cloud Shell):
  bash scripts/bootstrap-existing-vm.sh [--project ID] [--zone ZONE] [--name NAME] [--setup]

По умолчанию: только копирует skill в ~/codex-gcloud-amd64-nvidia-ai на VM.
--setup: после подтверждения запустить sudo/apt установку Docker, Git и NVIDIA Toolkit на VM.
Не создаёт, не удаляет и не останавливает VM.
HELP
}
while (($#)); do
  case "$1" in
    --project) PROJECT="${2:?Нужен PROJECT_ID}"; shift 2 ;;
    --zone) ZONE="${2:?Нужна зона}"; shift 2 ;;
    --name) VM="${2:?Нужно имя VM}"; shift 2 ;;
    --setup) APPLY=yes; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Неизвестный параметр: $1" >&2; exit 2 ;;
  esac
done
command -v gcloud >/dev/null || { echo 'Необходим gcloud CLI' >&2; exit 1; }
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
status="$(gcloud compute instances describe "$VM" --project="$PROJECT" --zone="$ZONE" --format='value(status)')"
[[ "$status" == RUNNING ]] || { echo "VM не запущена (status=$status)" >&2; exit 1; }
echo "Передача скилла на ${VM} (${PROJECT}, ${ZONE})"
gcloud compute scp --recurse "$ROOT" "${VM}:~/" --project="$PROJECT" --zone="$ZONE"
if [[ "$APPLY" == yes ]]; then
  [[ -t 0 ]] || { echo 'Установка требует подтверждения в терминале.' >&2; exit 2; }
  read -r -p 'Выполнить установку программ через sudo/apt на VM? Введи SETUP: ' confirm
  [[ "$confirm" == SETUP ]] || { echo 'Отменено'; exit 0; }
  gcloud compute ssh "$VM" --project="$PROJECT" --zone="$ZONE" \
    --command='bash "$HOME/codex-gcloud-amd64-nvidia-ai/scripts/setup-vm.sh"'
else
  echo 'Скилл скопирован. Для настройки ПО: подключись к VM и запусти bash ~/codex-gcloud-amd64-nvidia-ai/scripts/setup-vm.sh'
fi
