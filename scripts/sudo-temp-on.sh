#!/bin/bash
# sudo-temp-on.sh <USERNAME> [часов] — режим B: временный NOPASSWD на время настройки, снимается сам.
# Запускает пользователь в своём терминале (sudo спросит пароль):
#   scp sudo-temp-on.sh <alias>:/tmp/ && ssh -t <alias> 'sudo bash /tmp/sudo-temp-on.sh <USERNAME>; rm -f /tmp/sudo-temp-on.sh'
# Пока сервер отдан как root по ключу — агент сам: ssh root@<IP> 'bash -s <USERNAME>' < sudo-temp-on.sh
set -euo pipefail
U="${1:?пользователь}"
H="${2:-4}"
F=/etc/sudoers.d/90-setup-temp
[ "$(id -u)" -eq 0 ] || { echo "запускать через sudo"; exit 1; }
id "$U" >/dev/null

# Сначала таймер снятия, потом файл: если таймер не взвёлся, NOPASSWD не появится вовсе.
# Абсолютное время в UTC (--on-calendar), не --on-active: относительный таймер перевзводится каждым
# daemon-reload (любой apt install), и срок молча уезжает. UTC — чтобы TZ оболочки не сдвинул момент.
# Повторный запуск (продление): новый таймер со своим именем взводится ДО снятия старых,
# так что ни в один момент файл NOPASSWD не остаётся без таймера. Блокировка — от двух
# параллельных запусков, которые иначе сняли бы таймеры друг друга.
exec 9>/run/lock/sudo-temp-on.lock
flock -w 30 9 || { echo "уже идёт другой запуск sudo-temp-on"; exit 1; }
EXP=$(date -u -d "+$H hours" '+%F %T UTC')
NEW=sudo-temp-expire-$(date +%s)
systemd-run --quiet --unit="$NEW" --on-calendar="$EXP" /bin/rm -f "$F"
for t in $(systemctl list-timers --all --plain --no-legend 'sudo-temp-expire*' 2>/dev/null | grep -o 'sudo-temp-expire[^ ]*\.timer'); do
  [ "$t" = "$NEW.timer" ] || systemctl stop "$t" 2>/dev/null || true
done

TMP=$(mktemp /root/90-setup-temp.XXXX)
trap 'rm -f "$TMP"' EXIT
printf '%s ALL=(ALL) NOPASSWD:ALL\n' "$U" > "$TMP"
visudo -cf "$TMP" >/dev/null       # ОБЯЗАТЕЛЬНО: файл с ошибкой ломает sudo целиком
install -m 440 -o root -g root "$TMP" "$F"
echo "NOPASSWD для $U включён, снимется сам в $EXP"
echo "Перезагрузка убивает таймер, а файл остаётся: после reboot — systemctl list-timers 'sudo-temp-expire*'"
