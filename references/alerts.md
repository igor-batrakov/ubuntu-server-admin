# Алерты в Telegram и проверка ресурсов

## Алерты в Telegram — уровень 2 (узнавать о проблемах раньше пользователей)

**Уже сделано, если:** `sudo /usr/local/bin/tg-alert "✅ Тест"` приходит в Telegram и есть
`/etc/cron.d/healthcheck`.

**Агент предлагает, пользователь решает.** Формулировка: «Могу подключить алерты в Telegram:
бот напишет тебе, когда кончается диск или память, упал сервис, нужна перезагрузка или не
прошёл бэкап. Нужен бот от @BotFather, 5 минут. Без этого сервер будет молчать о проблемах,
и о падении бэкапа ты не узнаешь. Подключаем или пропускаем?» Пропуск записывается в паспорт.

Алерты должны быть понятны человеку, который не админ: эмодзи по типу, короткое имя сервера,
жирный заголовок «что случилось» и одна строка «чем грозит / что сделать». Не `ALERT: disk 87%`.

**Подключение** — скрипт на сервере, запускает пользователь в отдельном окне терминала (токен
вводится скрыто, chat_id определяется сам по твоему сообщению боту):
```bash
scp <каталог скилла>/scripts/tg-setup.sh <alias>:/tmp/ && ssh -t <alias> 'sudo bash /tmp/tg-setup.sh; rm -f /tmp/tg-setup.sh'
```
Результат — `/root/.config/tg-alert/env` (600) с `TG_TOKEN`, `TG_CHAT`, `TG_NAME`. Токен
живёт только там: не в коде скриптов, не в чате агента, не в истории браузера.

`/usr/local/bin/tg-alert` (агент кладёт через `install -m 755`):
```bash
#!/bin/bash
# tg-alert "Заголовок" ["что это значит и что делать"] — сообщение в Telegram.
# Настройки: /root/.config/tg-alert/env (создаёт tg-setup.sh из scripts/ скилла).
set -u
. /root/.config/tg-alert/env
esc() { printf '%s' "$1" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'; }
TEXT="<b>$(esc "$1")</b> — ${TG_NAME}"
[ $# -ge 2 ] && TEXT="${TEXT}
$(esc "$2")"
curl -fsS -m 10 "https://api.telegram.org/bot${TG_TOKEN}/sendMessage" \
  -d chat_id="${TG_CHAT}" -d parse_mode=HTML --data-urlencode text="$TEXT" >/dev/null
```
```bash
sudo /usr/local/bin/tg-alert "✅ Тест" "Если ты это читаешь — алерты работают."
```

**Проверка ресурсов** — cron-скрипт `/usr/local/bin/healthcheck.sh`, раз в час: диск, память,
«нужна перезагрузка» (если автоперезагрузка в `base-system.md` выключена), упавшие сервисы и больные
контейнеры. Контейнер с `restart: unless-stopped`, который падает по кругу или не проходит свой
healthcheck, в `systemctl --failed` не попадает — его видит только `docker ps`:
```bash
#!/bin/bash
# Раз в час. Диск > 85%, занято > 90% RAM (с учётом available), ждёт reboot, упавшие юниты,
# нездоровые контейнеры → Telegram
A=/usr/local/bin/tg-alert
DISK=$(df / | awk 'END{print $5+0}')
MEM=$(free | awk '/Mem/{printf "%.0f", ($2-$7)/$2*100}')
[ "$DISK" -gt 85 ] && $A "💾 Диск заполнен на ${DISK}%" "Скоро не будет места для логов и бэкапа. Освободи: sudo apt-get clean; sudo journalctl --vacuum-size=100M; посмотри du -sh /var/* | sort -h"
[ "$MEM" -gt 90 ] && $A "🧠 Память занята на ${MEM}%" "Сервис может быть убит системой. Кто ест: ps aux --sort=-%mem | head. Перезапусти его или добавь RAM/swap"
[ -f /var/run/reboot-required ] && [ "$(date +%H)" = "09" ] && $A "🔄 Нужна перезагрузка" "Обновилось ядро, защита заработает после reboot. Когда удобно: sudo reboot, затем проверка после перезагрузки из чеклиста"
FAILED=$(systemctl --failed --no-legend --plain | awk '{print $1}' | tr '\n' ' ')
[ -n "$FAILED" ] && $A "⚠️ Упал сервис: ${FAILED}" "Что случилось: sudo journalctl -u <имя> -n 50. Поднять: sudo systemctl restart <имя>"
# Контейнеры: не прошли свой healthcheck или перезапускаются по кругу. Без Docker вывод пуст
BAD=$( (docker ps --filter health=unhealthy --format '{{.Names}}'; docker ps --filter status=restarting --format '{{.Names}}') 2>/dev/null | sort -u | tr '\n' ' ')
[ -n "$BAD" ] && $A "🩺 Контейнер нездоров: ${BAD}" "Сервис в контейнере не отвечает или падает по кругу. Что случилось: sudo docker logs --tail 50 <имя>. Поднять: sudo docker restart <имя>"
exit 0
```
```bash
sudo chmod 755 /usr/local/bin/healthcheck.sh
# cron каждый час:
echo '0 * * * * root /usr/local/bin/healthcheck.sh' | sudo tee /etc/cron.d/healthcheck
sudo /usr/local/bin/healthcheck.sh && echo OK    # без алертов = пороги не превышены; сам канал проверен тестом выше
```

**Внешний uptime-мониторинг** (Better Stack / UptimeRobot / healthchecks.io, бесплатно) нужен,
только если на сервере есть публичный сайт или API: он пингует снаружи и пишет, если упал.
На сервере без публичного сервиса пропускай и отметь в паспорте.

> ⚠️ **Без `tg-alert` о проблемах никто не узнает** — вывод cron уходит в почту root, которую на
> свежем VPS никто не доставляет (нет MTA). Пропустил раздел — так и живи, но осознанно.
