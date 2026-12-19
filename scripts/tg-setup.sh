#!/bin/bash
# tg-setup.sh — подключить Telegram-алерты. Выполняется НА СЕРВЕРЕ под root,
# запускает пользователь в отдельном окне терминала (токен вводится скрыто, агент его не видит):
#   scp scripts/tg-setup.sh <alias>:/tmp/ && ssh -t <alias> sudo bash /tmp/tg-setup.sh
# Результат: /root/.config/tg-alert/env (600) с TG_TOKEN, TG_CHAT, TG_NAME. Его читает tg-alert.
# До запуска: создай бота у @BotFather (получишь токен). chat_id скрипт определит по одноразовому
# коду, который ты отправишь боту, и спросит подтверждение. Если на сервере уже есть tg-alert старого формата —
# сначала замени его на новый (references/alerts.md), иначе тестовое сообщение уйдёт в старом виде.
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "нужен root: sudo bash $0"; exit 1; }
ENV_FILE=/root/.config/tg-alert/env

read -rsp "Токен бота от @BotFather (ввод скрыт, символы не видны): " TOKEN; echo
[ -n "$TOKEN" ] || { echo "пустой токен"; exit 1; }
API="https://api.telegram.org/bot${TOKEN}"

ME=$(curl -fsS -m 10 "$API/getMe" 2>/dev/null | sed -n 's/.*"username":"\([^"]*\)".*/\1/p' || true)
[ -n "$ME" ] || { echo "Telegram не принял токен (getMe). Проверь его у @BotFather и запусти снова"; exit 1; }
echo "бот найден: @$ME"

read -rp "chat_id (Enter — определить по одноразовому коду): " CHAT
if [ -z "$CHAT" ]; then
  # Не «последний чат из getUpdates»: боту мог написать кто угодно. Берём только чат, откуда
  # пришёл одноразовый код, и показываем, кто это, до записи настроек.
  CODE=$(openssl rand -hex 3)
  echo "Отправь боту @$ME сообщение с кодом: $CODE   (жду до 2 минут)"
  for _ in $(seq 24); do
    # без offset и без allowed_updates: не подтверждать чужие обновления и не менять фильтр бота
    UPD=$(curl -fsS -m 10 "$API/getUpdates" 2>/dev/null || true)
    if printf '%s' "$UPD" | grep -q '"error_code":409'; then
      echo "у бота включён webhook, getUpdates недоступен. Узнай свой chat_id у @userinfobot и введи руками"; exit 1
    fi
    FOUND=$(printf '%s' "$UPD" | CODE="$CODE" python3 -c '
import json, os, sys
code = os.environ["CODE"]
for u in json.load(sys.stdin).get("result", []):
    m = u.get("message") or {}
    if (m.get("text") or "").strip() == code:
        c, f = m["chat"], m.get("from", {})
        who = "@" + f["username"] if f.get("username") else f.get("first_name", "?")
        print(c["id"], c.get("type", "?"), who)
' 2>/dev/null | tail -1 || true)
    [ -n "$FOUND" ] && break
    # Без offset Telegram отдаёт только первые 100 непрочитанных: новое сообщение туда не попадёт
    if [ "$(printf '%s' "$UPD" | grep -o '"update_id"' | wc -l)" -ge 100 ]; then
      echo "у бота 100+ непрочитанных обновлений — код не найти. Узнай свой chat_id у @userinfobot и запусти скрипт снова, введя его"; exit 1
    fi
    sleep 5
  done
  [ -n "$FOUND" ] || { echo "код не пришёл. Проверь, что пишешь именно @$ME, и запусти скрипт снова"; exit 1; }
  read -r CHAT CTYPE WHO <<< "$FOUND"
  echo "код пришёл: чат $CHAT ($CTYPE), отправитель $WHO"
  read -rp "Это ты, алерты слать сюда? (напиши: да) " OK
  [ "$OK" = "да" ] || { echo "не подтверждено — ничего не записано"; exit 1; }
fi

echo "Имя сервера в алертах: короткое и понятное тебе, например ssh-alias. У хостеров hostname часто"
echo "это номер заказа вроде v1036565 — такое имя в 3 часа ночи ничего не скажет."
read -rp "Имя сервера для алертов [$(hostname -s)]: " NAME
NAME=${NAME:-$(hostname -s)}
NAME=${NAME//\'/}

install -d -m 700 /root/.config/tg-alert
umask 077
printf "TG_TOKEN='%s'\nTG_CHAT='%s'\nTG_NAME='%s'\n" "$TOKEN" "$CHAT" "$NAME" > "$ENV_FILE"
chmod 600 "$ENV_FILE"
echo "записан $ENV_FILE"

if [ -x /usr/local/bin/tg-alert ]; then
  /usr/local/bin/tg-alert "✅ Алерты подключены" "Сервер «$NAME» будет писать сюда о диске, памяти, перезагрузке, упавших сервисах и бэкапе."
  echo "тестовое сообщение отправлено — проверь Telegram"
else
  echo "теперь положи /usr/local/bin/tg-alert (references/alerts.md) и проверь: sudo tg-alert '✅ Тест'"
fi
