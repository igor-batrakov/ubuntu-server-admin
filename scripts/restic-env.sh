#!/bin/bash
# restic-env.sh [--existing] — создать /root/.config/restic/env для restic.
#   без ключа:   новый репозиторий — пароль генерируется НА СЕРВЕРЕ и показывается один раз;
#   --existing:  восстановление или второй сервер — пароль существующего репозитория вводится
#                скрыто (из менеджера паролей), скрипт проверяет его на репозитории.
# Запускает пользователь в отдельном окне терминала (агент пароль не видит):
#   scp restic-env.sh <alias>:/tmp/ && ssh -t <alias> 'sudo bash /tmp/restic-env.sh; rm -f /tmp/restic-env.sh'
# Файл пишется только в самом конце, после подтверждения или проверки: оборванный запуск
# не оставит на сервере пароля, которого нет в менеджере паролей.
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "нужен root: sudo bash $0"; exit 1; }
ENV_FILE=/root/.config/restic/env
MODE=new; [ "${1:-}" = "--existing" ] && MODE=existing
if [ -f "$ENV_FILE" ]; then
  echo "$ENV_FILE уже есть — не перезаписываю: пароль существующего репозитория терять нельзя"; exit 1
fi

echo "Куда бэкапить (RESTIC_REPOSITORY). Примеры:"
echo "  b2:<bucket>:prod-backup            Backblaze B2 (нужны Key ID и Application Key)"
echo "  sftp:user@host:/path               rsync.net или свой сервер по SSH"
echo "  s3:https://<endpoint>/<bucket>     любой S3 (ключи — как AWS_ACCESS_KEY_ID/SECRET)"
echo "  /var/backups/restic-test           локально: только для учебного прогона, это НЕ бэкап"
read -rp "RESTIC_REPOSITORY: " REPO
[ -n "$REPO" ] || { echo "пусто"; exit 1; }

KID=""; KSEC=""
case "$REPO" in
  b2:*|s3:*)
    read -rsp "Ключ доступа к хранилищу — ID (ввод скрыт): " KID; echo
    read -rsp "Ключ доступа к хранилищу — секрет (ввод скрыт): " KSEC; echo
    [ -n "$KID" ] && [ -n "$KSEC" ] || { echo "для b2:/s3: нужны оба ключа"; exit 1; } ;;
esac
read -rp "healthchecks.io ping-URL (Enter — пропустить dead-man's switch): " HC

if [ "$MODE" = existing ]; then
  read -rsp "Пароль существующего репозитория (ввод скрыт): " PW; echo
  read -rsp "Ещё раз: " PW2; echo
  [ -n "$PW" ] && [ "$PW" = "$PW2" ] || { echo "пароли пусты или не совпали"; exit 1; }
  unset PW2
else
  PW=$(openssl rand -base64 24)
  echo
  echo "================================================================================"
  echo "ПАРОЛЬ РЕПОЗИТОРИЯ restic — показан ОДИН раз. Сохрани в менеджер паролей СЕЙЧАС:"
  echo
  echo "    $PW"
  echo
  echo "Это третий секрет сервера (первые два — пароли root и sudo). Без него все бэкапы"
  echo "нечитаемы навсегда. На сервере он будет лежать только в $ENV_FILE (600)."
  echo "================================================================================"
  read -rp "Сохранил в менеджер паролей? (напиши: да) " OK
  [ "$OK" = "да" ] || { echo "не подтверждено — ничего не записано, запусти скрипт заново"; exit 1; }
fi

install -d -m 700 /root/.config/restic
umask 077
TMP=$(mktemp /root/.config/restic/env.XXXX)
trap 'rm -f "$TMP"' EXIT
{
  printf 'export RESTIC_REPOSITORY=%q\n' "$REPO"
  printf 'export RESTIC_PASSWORD=%q\n' "$PW"
  case "$REPO" in
    b2:*) printf 'export B2_ACCOUNT_ID=%q\nexport B2_ACCOUNT_KEY=%q\n' "$KID" "$KSEC" ;;
    s3:*) printf 'export AWS_ACCESS_KEY_ID=%q\nexport AWS_SECRET_ACCESS_KEY=%q\n' "$KID" "$KSEC" ;;
  esac
  printf 'export HC_PING_URL=%q\n' "$HC"
} > "$TMP"

if [ "$MODE" = existing ]; then
  command -v restic >/dev/null || { echo "нет restic: sudo apt install restic -y, затем снова"; exit 1; }
  # Проверка пароля и ключей на самом репозитории, до записи файла
  # shellcheck disable=SC1090  # файл, который мы только что записали
  if ! ( . "$TMP" && restic cat config >/dev/null 2>&1 ); then
    echo "репозиторий не открылся с этим паролем или ключами — ничего не записано"; exit 1
  fi
  echo "репозиторий открылся, пароль верный"
fi

# ln, а не mv: атомарно и с отказом, если файл уже появился (параллельный запуск записал свой
# пароль и, может быть, уже инициализировал репозиторий — его перезапись сломала бы бэкапы)
if ! ln "$TMP" "$ENV_FILE" 2>/dev/null; then
  echo "$ENV_FILE появился, пока шла настройка (другой запуск?) — не перезаписываю, этот пароль не применён"; exit 1
fi
rm -f "$TMP"; chmod 600 "$ENV_FILE"; trap - EXIT
if [ "$MODE" = existing ]; then
  echo "готово: $ENV_FILE записан. Дальше — restic snapshots (backups.md, раздел 9)"
else
  echo "готово: $ENV_FILE записан. Дальше — restic init (backups.md, раздел 4)"
fi
