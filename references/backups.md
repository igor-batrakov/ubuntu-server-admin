# Бэкапы: выбор, restic offsite, данные VPN

## 0. Выбор варианта — уровень 2. Без какого-то бэкапа сервер не «прод»

**Уже сделано, если:** `systemctl list-timers backup-daily.timer` показывает `NEXT`,
`backup-failed.service` существует, и тестовое восстановление (раздел 7 ниже) проходило.
Либо у хостера включены снапшоты/автобэкапы и ты хотя бы раз восстанавливался из них.

Алерт о падении бэкапа опирается на `tg-alert` из `alerts.md`. Если алерты пропущены, шаг
с `OnFailure` (раздел 6) тоже пропускается, и это записывается в паспорт.

**Агент предлагает выбор и не решает сам:**

| Вариант | Что это | Плюсы | Минусы |
|---|---|---|---|
| **A. Снапшоты / автобэкапы хостера** | Включаются в панели, обычно за небольшую плату | Ноль настройки, восстановление кнопкой | Лежат у того же хостера: авария или блокировка аккаунта уносит и сервер, и копии. Восстановление «весь диск целиком», не отдельный файл |
| **B. restic в offsite-хранилище** (разделы 1–9 ниже) | Ежедневно, зашифровано, в чужое облако (B2, rsync.net, любой S3) | Переживает гибель хостера, восстановление файла или всего сервера, алерт при падении | Нужен аккаунт в хранилище и час на настройку |
| **C. Пропустить** | — | — | Потеря диска = потеря всего. Агент говорит это прямо и записывает в паспорт |

A и B можно совмещать: снапшот хостера как быстрый откат, restic как страховка от хостера.
Вариант «restic в локальный каталог» годится только для учебного прогона: это не бэкап.

Ключевые принципы варианта B, которые НЕЛЬЗЯ нарушать:

1. **Бэкап обязан быть offsite.** Копия на том же сервере (или диске) не спасёт при гибели
   сервера/диска. Минимум — внешнее хранилище (S3-совместимое: Backblaze B2, rsync.net и т.п.).
2. **Пароль шифрования repo храни ВНЕ сервера** (менеджер паролей). Потерял пароль →
   все бэкапы навсегда нечитаемы. Это самый частый способ остаться без бэкапа. Пароль
   генерирует `scripts/restic-env.sh` на сервере и показывает **один раз** в терминале
   пользователя; скрипт не идёт дальше, пока пользователь не напишет «да» на вопрос
   «сохранил в менеджер?». Это третий секрет сервера после паролей root и sudo, он **не** в
   `~/.vps/<host>.env` — тот файл только про пароли.
3. **Бэкап без проверки восстановления — не бэкап.** Хотя бы раз сделай тестовый restore
   (раздел 7, «Учебное восстановление»).
4. **Автоматизация:** ежедневный запуск через systemd timer + ротация старых снапшотов.
5. **Падение бэкапа должно быть заметно.** На свежем VPS нет почты, поэтому упавший таймер
   молчит месяцами. Нужны два сигнала: алерт при ошибке скрипта (`OnFailure` → Telegram) и
   dead-man's switch (healthchecks.io ждёт «я прошёл» и сам пишет, если пинга нет). Настраивается
   в разделе 6, а канал Telegram (`tg-alert`) — в `alerts.md`.

### Что бэкапить

Думай **категориями**, а не отдельными путями — так ничего не забудешь:

| Категория | Примеры путей | Зачем |
|-----------|---------------|-------|
| **Конфиги системы** | `/etc` целиком | nginx, ssh, ufw, fail2ban, systemd-юниты — чтобы поднять сервер «как был» |
| **Данные приложения** | `/home/<USERNAME>/app/data`, `/var/lib/<service>` | то, что нельзя переустановить: пользовательский контент, загрузки |
| **Данные контейнеров** | каталоги compose-проектов (`/opt/<проект>`: compose-файл, `.env`, bind-mount), тома Docker (`/var/lib/docker/volumes/<том>/_data`) | в контейнере живут БД, ключи VPN, сертификаты. Список источников: `sudo docker inspect -f '{{.Name}}: {{range .Mounts}}{{.Source}} {{end}}' $(sudo docker ps -aq)`, системные ro-пути вроде `/lib/modules` не нужны. SQLite внутри (`*.db`) — дампом, строка ниже |
| **Дампы БД** | `/var/backups/*.sql.gz` | дамп через `pg_dump`/`.backup` **перед** restic (живой файл БД может быть битым) |
| **Секреты приложения** | `.env` приложения, `/root/.config/*`, `/root/.acme.sh` (если сертификаты выпускает acme.sh) | бэкапятся зашифрованно (restic шифрует repo). Пароль шифрования — **вне сервера**. Паролей root/sudo на сервере нет — они только в менеджере паролей |
| **Паспорт сервера** | `/root/server-notes.md` | чтобы при восстановлении помнить, что и зачем было настроено |

**Что НЕ бэкапить** (переустанавливается, только раздувает бэкап):
`node_modules`, `.venv`/`venv`, Docker-образы (`docker pull`), системные пакеты (`apt`),
кэши, `/var/log`, `/tmp`. Эти пути уже в `--exclude` скрипта (раздел 5).

`diagnose.sh` сверяет каталоги compose-проектов, тома контейнеров и `/root/.acme.sh` с
`PATHS` в `backup-now` и даёт `[!!]` на всё, что идёт мимо бэкапа. Контейнер, поставленный
после настройки бэкапа, так и находится.

### Сколько хранить (retention) — выбери политику

restic хранит дедуплицированные снапшоты, поэтому «больше копий» стоит дёшево по месту.
Команда: `restic forget --prune --keep-daily N --keep-weekly N --keep-monthly N`.

| Политика | Команда | Кому подходит | Обоснование |
|----------|---------|---------------|-------------|
| **Базовая** *(дефолт)* | `--keep-daily 7 --keep-weekly 4 --keep-monthly 6` | Большинство прод-серверов | Откат на любой из 7 дней + история до полугода. Ловит и свежую ошибку, и «когда же это сломалось». Уже стоит в скрипте (раздел 5). |
| **Лёгкая** | `--keep-daily 7 --keep-weekly 4` | Сайты/боты без ценных накопительных данных | ~1 месяц истории. Минимум места, проще. Подходит, если потеря старых данных некритична. |
| **Долгая** | `--keep-daily 14 --keep-weekly 8 --keep-monthly 12` | БД с важными данными, финансы, юр.требования | Год истории + 2 недели по дням. Дороже по месту, но защищает от «тихой» порчи данных, замеченной не сразу. |

> **Рекомендация для новичка:** начни с **Базовой** — она покрывает оба сценария (быстрый
> откат и долгая история) при копеечной стоимости хранения. Перейти на Долгую можно в любой
> момент, просто поменяв числа в `forget` — старые снапшоты не теряются задним числом.

> **Важно про БД:** retention бессмыслен, если бэкапишь «живой» файл БД — он может быть
> повреждён. Всегда сначала делай дамп (`pg_dump` / SQLite `.backup`), а restic бэкапит дамп.

---

## Вариант B: restic offsite
Цель: ежедневный зашифрованный бэкап в **offsite**-хранилище, с ротацией старых копий,
проверкой целостности и **проверенным восстановлением**.

### Почему restic

- Шифрование «из коробки» (бэкап безопасно хранить у стороннего провайдера).
- Дедупликация — повторные бэкапы занимают мало места (хранятся только изменения).
- Один бинарь, простые команды, поддерживает много бэкендов (S3, Backblaze B2, SFTP, локально).

### Четыре железных правила

1. **Offsite обязателен.** Бэкап на том же сервере/диске не спасёт при гибели сервера.
2. **Пароль шифрования (`RESTIC_PASSWORD`) храни ВНЕ сервера** — в менеджере паролей.
   Потеряешь → бэкапы навсегда нечитаемы. Запиши его ДО первого бэкапа.
3. **Непроверенный бэкап — не бэкап.** Сделай тестовый restore (см. ниже) до того, как
   понадеешься на бэкап в реальной аварии.
4. **Молчащий бэкап — не бэкап.** Упавший таймер на VPS без почты никто не заметит. Раздел 6
   настраивает два сигнала: алерт при ошибке и dead-man's switch, если бэкап не запустился вовсе.

---

## 1. Установка

```bash
sudo apt install restic -y
restic version
```

## 2. Выбор offsite-хранилища

Для новичка проще всего S3-совместимое облако (дёшево, без своего железа):

| Вариант | Чем хорош |
|---------|-----------|
| **Backblaze B2** | Очень дёшево, нативная поддержка в restic, простая регистрация |
| **rsync.net** | Тариф «для borg/restic», доступ по SSH/SFTP |
| **Любой S3** (AWS/Wasabi/Hetzner) | Стандарт, restic умеет нативно |

> Не используй для прод-бэкапа Google Drive / Dropbox через костыли — ненадёжно.

## 3. Секреты — в защищённый файл на сервере, мимо агента

`/root/.config/restic/env` (только root, 600) создаёт `scripts/restic-env.sh`. Пароль
репозитория генерируется **на сервере** и показывается **один раз** в терминале пользователя:
через агента, его контекст и локальный диск он не проходит. Запускает пользователь в
отдельном окне терминала:
```bash
scp <каталог скилла>/scripts/restic-env.sh <alias>:/tmp/ && ssh -t <alias> 'sudo bash /tmp/restic-env.sh; rm -f /tmp/restic-env.sh'
```
Скрипт спросит: куда бэкапить (`b2:<bucket>:prod-backup`, `sftp:user@host:/path`,
`s3:https://<endpoint>/<bucket>`), ключи хранилища (ввод скрыт), ping-URL healthchecks.io
(Enter — пропустить: тогда о **пропущенном** запуске узнаешь только по тишине, алерт об
**упавшем** запуске будет всё равно). Затем покажет пароль и не запишет файл, пока не
ответишь «да» на «сохранил в менеджер паролей?» — оборванный запуск файла не оставит.
Для **существующего** репозитория (восстановление, перенос на новый сервер) — `--existing`:
пароль вводится скрыто и проверяется на репозитории до записи файла.

> **Это третий секрет сервера** после паролей root и sudo, и он не в `~/.vps/<host>.env`.
> Запись в менеджере назови понятно: «restic <hostname>». Потеря пароля = все бэкапы мертвы.

healthchecks.io: бесплатный check, период 1 day, grace 2 hours, уведомление в Telegram/email.

## 4. Инициализация репозитория (один раз)

```bash
sudo bash -c 'source /root/.config/restic/env && restic init'
```

## 5. Скрипт бэкапа

`/usr/local/bin/backup-now` (`chmod +x`, владелец root):
```bash
#!/bin/bash
set -euo pipefail
source /root/.config/restic/env

# Для БД — делай дамп ПЕРЕД бэкапом (бэкап «живого» файла БД может быть битым).
# Дамп кладём в /var/backups, и этот путь ОБЯЗАТЕЛЬНО есть в PATHS ниже:
# mkdir -p /var/backups
# sudo -u postgres pg_dump mydb | gzip > /var/backups/mydb-$(date +%F).sql.gz
# для SQLite: sqlite3 /path/app.db ".backup /var/backups/app.db"   (имя без даты: историю хранит restic)
# SQLite контейнера — тот же .backup по файлу на хосте (bind-mount), нужен пакет sqlite3:
# — функцией dump() из раздела 10 (проверка целостности, отказ при пропавшей базе)
# Чистим старые дампы локально (restic уже хранит историю):
# find /var/backups -name '*.sql.gz' -mtime +7 -delete

# СПИСОК ПУТЕЙ — подставь свои (выше, «Что бэкапить»).
# Если репозиторий локальный (учебный прогон) — он НЕ должен лежать внутри этих путей,
# иначе бэкап пишет сам себя.
PATHS=(
  /etc                       # конфиги системы
  /root/server-notes.md      # паспорт сервера (passport.md)
  /root/.config              # env restic и tg-alert, чтобы восстановить обвязку
  /home/<USERNAME>/app       # код/данные приложения (НЕ node_modules/venv)
  /var/lib/<service>         # данные сервиса
  /opt/<проект>              # compose-проект: compose-файл, .env, bind-mount данных
  /var/lib/docker/volumes/<том>/_data   # именованный том Docker (список: выше, «Что бэкапить»)
  /root/.acme.sh             # сертификаты и ключи, если выпускает acme.sh
  /var/backups               # дампы БД (если делаешь дамп выше)
)
# Лишние строки убери: несуществующий путь restic считает ошибкой, бэкап упадёт.
# Живые файлы SQLite, которые выше дампятся через .backup, исключи вместе с -wal и -shm:
# добавь к restic backup  --exclude '/opt/3x-ui/db/x-ui.db*'  — восстанавливать только из дампа.

restic backup "${PATHS[@]}" \
  --exclude-caches \
  --exclude '*/node_modules' --exclude '*/.venv' --exclude '*/venv'

# Ротация: храним 7 дней + 4 недели + 6 месяцев, остальное удаляем
restic forget --prune --keep-daily 7 --keep-weekly 4 --keep-monthly 6

# Проверка целостности: ежедневно 10% данных, первого числа — всё целиком.
# (Доля 1/30 на маленьком репозитории округляется до нуля пакетов и не проверяет ничего.)
if [ "$(date +%d)" = "01" ]; then
  restic check --read-data
else
  restic check --read-data-subset=10%
fi

# Dead-man's switch: сообщаем healthchecks.io «бэкап прошёл». Сюда доходим только если
# всё выше отработало (set -e). Нет пинга к сроку → healthchecks сам пришлёт алерт.
# Именно if, а не «[ ] && curl»: иначе при пустом HC_PING_URL скрипт завершится с кодом 1,
# systemd сочтёт бэкап упавшим и OnFailure пришлёт ложный «BACKUP FAILED».
if [ -n "${HC_PING_URL:-}" ]; then
  curl -fsS -m 10 --retry 3 "$HC_PING_URL" >/dev/null
fi
```

Запусти вручную первый раз и убедись, что прошло без ошибок, а в healthchecks.io check
стал зелёным:
```bash
sudo /usr/local/bin/backup-now
```

## 6. Автозапуск ежедневно (systemd timer — надёжнее cron) + алерт о падении

Нужен `/usr/local/bin/tg-alert` из `alerts.md` (сначала проверь, что тестовое
сообщение доходит). Если алерты пропущены осознанно — `OnFailure` ниже не ставь, а в паспорт
запиши, что о падении бэкапа никто не сообщит.

`/etc/systemd/system/backup-failed.service` — срабатывает, когда бэкап завершился ошибкой:
```ini
[Unit]
Description=Alert on restic backup failure
[Service]
Type=oneshot
ExecStart=/usr/local/bin/tg-alert "🔴 Бэкап не прошёл" "Ночная копия не сделана — пока не починишь, свежего бэкапа нет. Что случилось: sudo journalctl -u backup-daily.service -n 50"
```

`/etc/systemd/system/backup-daily.service`:
```ini
[Unit]
Description=Daily restic backup
OnFailure=backup-failed.service
[Service]
Type=oneshot
ExecStart=/usr/local/bin/backup-now
```

> Два сигнала дополняют друг друга: `OnFailure` ловит **ошибку** скрипта (нет доступа к
> хранилищу, неверный пароль, кончилось место), healthchecks.io — ситуацию, когда скрипт
> **не запустился вовсе** (таймер выключен, сервер лежит). Одного недостаточно.

`/etc/systemd/system/backup-daily.timer`:
```ini
[Unit]
Description=Run restic backup daily
[Timer]
OnCalendar=*-*-* 03:00:00
Persistent=true
[Install]
WantedBy=timers.target
```

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now backup-daily.timer
systemctl list-timers backup-daily.timer

# Проверь связку СКВОЗНЯКОМ, а не только отправку: временно ломаем бэкап и смотрим,
# что backup-failed запустился сам. (Просто `start backup-failed.service` проверяет
# лишь Telegram, но не OnFailure.)
# Override — в /run (runtime): не трогает /etc и сам исчезнет при перезагрузке, даже если
# сессия оборвётся до очистки. Имя своё, чужой drop-in не перезаписывается.
D=/run/systemd/system/backup-daily.service.d
sudo mkdir -p "$D"
printf '[Service]\nExecStart=\nExecStart=/bin/false\n' | sudo tee "$D/zz-onfailure-test.conf"
sudo systemctl daemon-reload && sudo systemctl start backup-daily.service; true
sudo rm -f "$D/zz-onfailure-test.conf" && sudo systemctl daemon-reload   # убрать сразу, до проверок
# oneshot-юнит не бывает «active», поэтому ActiveEnterTimestamp у него всегда пуст — смотри время запуска:
systemctl show backup-failed.service -p ExecMainStartTimestamp   # только что? → в Telegram пришло «🔴 Бэкап не прошёл»
systemctl cat backup-daily.service | grep -c /bin/false        # 0 — тестовая поломка снята
sudo systemctl reset-failed backup-daily.service
sudo systemctl start backup-daily.service && echo 'настоящий бэкап прошёл'
```

> `Persistent=true` — если сервер был выключен в 03:00, бэкап догонится при старте.

---

## 7. Учебное восстановление (ОБЯЗАТЕЛЬНО)

Проверь, что бэкап реально восстанавливается. Делай это **сразу после настройки** и потом раз в месяц.

```bash
source /root/.config/restic/env   # под sudo -i

# Список снапшотов — видишь свежие даты?
restic snapshots --compact

# Восстановить ОДИН файл/папку в /var/tmp (не поверх боевых данных!):
restic restore latest --target /var/tmp/restore-test --include /etc/hostname --include /etc/fail2ban
# Сравнение побайтно, не «на глаз»: пустой вывод diff = совпало
diff -r /var/tmp/restore-test/etc/fail2ban /etc/fail2ban && cmp /var/tmp/restore-test/etc/hostname /etc/hostname && echo 'восстановление совпало'
rm -rf /var/tmp/restore-test

# Полный restore конкретного снапшота (для реальной аварии):
# restic restore <SNAPSHOT_ID> --target /var/tmp/full-restore
```

> Именно `/var/tmp`, а не `/tmp`: на Ubuntu 26.04 `/tmp` живёт в оперативной памяти, полный
> restore туда съест RAM и пропадёт после перезагрузки.

Если напечаталось «восстановление совпало» — бэкап рабочий. Если нет — чини, пока не авария.

## 8. Диагностика

```bash
# Бэкап не идёт — смотри лог сервиса
sudo journalctl -u backup-daily.service -n 50

# Repo доступен и не повреждён?
sudo bash -c 'source /root/.config/restic/env && restic check'

# Сколько занимает в облаке / сколько снапшотов
sudo bash -c 'source /root/.config/restic/env && restic stats'
```

**Типичные ошибки:**
- `Fatal: wrong password` — неверный `RESTIC_PASSWORD` (тот ли пароль из менеджера?).
- `unable to open repository` — неверные ключи доступа к хранилищу или имя bucket.
- Бэкап огромный — забыл исключить `node_modules`/`venv`/кэши/логи.
- Снапшоты старые — таймер не запускается (`systemctl list-timers`, проверь `enable`).
- Пришёл алерт от healthchecks.io, а от Telegram нет — скрипт не запускался: таймер выключен
  или сервер был недоступен. Смотри `systemctl status backup-daily.timer`.

---

## 9. Runbook «Сервер умер» — восстановление на новый VPS

Сценарий: диск погиб, хостер удалил сервер, или его взломали и проще пересоздать. Есть
offsite-репозиторий restic и пароль от него в менеджере паролей. Порядок:

**1. Новый чистый VPS** той же версии Ubuntu (см. паспорт сервера — он тоже в бэкапе).
Пройди `ssh.md` и `firewall.md` (пользователь, ключи, hardening, UFW) — это быстрее и
безопаснее, чем тащить чужой `/etc` на новую систему.

**2. Подключи репозиторий** (секреты — из менеджера паролей, не из головы):
```bash
sudo apt install restic -y
sudo mkdir -p /root/.config/restic && sudo chmod 700 /root/.config/restic
# /root/.config/restic/env — тем же скриптом с ключом --existing: пароль СУЩЕСТВУЮЩЕГО
# репозитория вводится скрыто из менеджера паролей и проверяется на репозитории (раздел 3)
#   scp <каталог скилла>/scripts/restic-env.sh <alias>:/tmp/ && ssh -t <alias> 'sudo bash /tmp/restic-env.sh --existing; rm -f /tmp/restic-env.sh'
sudo bash -c 'source /root/.config/restic/env && restic snapshots --compact'   # видишь снапшоты?
```
`Fatal: wrong password` → пароль не тот; `unable to open repository` → ключи хранилища или
имя bucket. Дальше не иди, пока список снапшотов не показался.

**3. Восстанови всё в отдельный каталог, не поверх системы:**
```bash
sudo mkdir -p /var/tmp/restore
sudo bash -c 'source /root/.config/restic/env && restic restore latest --target /var/tmp/restore'
sudo ls /var/tmp/restore            # etc/  home/  root/  var/
sudo cat /var/tmp/restore/root/server-notes.md   # паспорт: что и как было настроено
```

**4. Верни данные приложения и БД** — по паспорту сервера:
```bash
# данные приложения — на прежнее место
sudo rsync -a /var/tmp/restore/home/<USERNAME>/app/ /home/<USERNAME>/app/
sudo chown -R <USERNAME>:<USERNAME> /home/<USERNAME>/app
# БД — из дампа, а не из файлов БД
zcat /var/tmp/restore/var/backups/mydb-<дата>.sql.gz | sudo -u postgres psql mydb
# SQLite: cp /var/tmp/restore/var/backups/app-<дата>.db /path/app.db
# compose-проект: вернуть каталог, затем подтянуть образы и поднять
sudo rsync -a /var/tmp/restore/opt/<проект>/ /opt/<проект>/
# именованный том: создать его и вернуть содержимое ДО первого запуска контейнера
sudo docker volume create <том>
sudo rsync -a /var/tmp/restore/var/lib/docker/volumes/<том>/_data/ /var/lib/docker/volumes/<том>/_data/
cd /opt/<проект> && sudo docker compose up -d
```

**5. Конфиги из `/etc` — выборочно, файл за файлом.** Сравнивай с новой системой и переноси
только своё: `nginx/sites-available/<app>`, `fail2ban/jail.d/sshd.local`, юниты в
`systemd/system/`, `docker/daemon.json`, `letsencrypt/` (или просто перевыпусти сертификат).
```bash
diff /var/tmp/restore/etc/nginx/sites-available/<app> /etc/nginx/sites-available/<app>
```
> **Никогда не копируй `/etc` целиком поверх новой системы.** Там `fstab`, `machine-id`,
> `netplan`, `hostname`, ключи хоста sshd от старой машины — новая перестанет грузиться или
> потеряет сеть. `/etc` в бэкапе нужен как справочник, а не как образ.

**6. Подними приложение, проверь снаружи** (`curl -sI https://<DOMAIN>`), затем настрой
бэкап заново на **этом** сервере (разделы 5–6: тот же репозиторий, новый снапшот пойдёт в ту же
историю) и алерты (`alerts.md`).

**7. Запиши в паспорт сервера** дату и причину восстановления, что пришлось делать руками —
это и есть список того, что в следующий раз надо положить в бэкап.

Время на всё при готовом бэкапе — час-два. Без учебного восстановления из раздела 7 те же
шаги растягиваются на день из-за сюрпризов, поэтому раздел 7 обязателен.

---

## 10. Данные VPN — в ежедневный бэкап (последний шаг установки VPN)

wg-easy и 3x-ui хранят клиентов, ключи и параметры обфускации в SQLite внутри своих каталогов.
Если диск погибнет без них, всех клиентов и ключи придётся создавать и раздавать заново.
После установки VPN дописать в `PATHS` скрипта `/usr/local/bin/backup-now`:

| Путь | Что там |
|---|---|
| `/opt/3x-ui` | compose, `db/x-ui.db` (inbound'ы, клиенты), сертификаты |
| `/opt/wg-easy` | compose |
| `/var/lib/docker/volumes/wg-easy_etc_wireguard/_data` | `wg-easy.db` (клиенты, ключи, параметры AWG), `wg0.conf` |
| `/root/.acme.sh` | сертификаты и аккаунт, если выпускает acme.sh |
| `/root/.config` | `admin.env` панелей и прочие секреты (бэкап зашифрован) |
| `/var/backups/db-dumps` | дампы SQLite (ниже) |

Только реально существующие пути (несуществующий restic считает ошибкой). Имя тома —
`<каталог compose>_etc_wireguard`, сверить: `docker inspect wg-easy --format
'{{range .Mounts}}{{.Source}} {{end}}'`.

**SQLite — дампом, а не живым файлом.** `x-ui.db` работает в режиме WAL: на стенде
основной файл весил 4 КБ, а данные лежали в `x-ui.db-wal` (1,6 МБ). Копия одного файла
пустая, копия пары, снятая на ходу, может оказаться несогласованной. В `backup-now` перед
`restic backup` (нужен пакет `sqlite3`):

```bash
DUMPS=/var/backups/db-dumps          # в дампах ключи клиентов — только root
mkdir -p "$DUMPS" && chmod 700 "$DUMPS"
dump() {  # dump <живая БД> <имя дампа>: атомарно, с ожиданием блокировки и проверкой копии
  [ -f "$1" ] || { echo "нет базы $1 — компонент удалён или путь сменился"; return 1; }
  sqlite3 -cmd '.timeout 10000' "$1" ".backup $DUMPS/$2.tmp" || return 1
  [ "$(sqlite3 "$DUMPS/$2.tmp" 'PRAGMA integrity_check')" = ok ] || { echo "дамп $2 битый"; return 1; }
  mv "$DUMPS/$2.tmp" "$DUMPS/$2"
}
# Строки — только для УСТАНОВЛЕННЫХ компонентов: отсутствие базы — ошибка, а не пропуск,
# иначе после смены пути в db-dumps навсегда останется старая копия, а бэкап будет «зелёным».
dump /opt/3x-ui/db/x-ui.db x-ui.db
dump /var/lib/docker/volumes/wg-easy_etc_wireguard/_data/wg-easy.db wg-easy.db
```
Под `set -e` скрипта ошибка дампа роняет бэкап, и `OnFailure` шлёт алерт — так и нужно.
Удалил компонент — убери его строку `dump` вместе с путями из `PATHS`.

Живые файлы исключить из `restic backup`:
`--exclude '/opt/3x-ui/db/x-ui.db*' --exclude '/var/lib/docker/volumes/wg-easy_etc_wireguard/_data/wg-easy.db*'`
(проверить `restic backup --dry-run -vv … | grep '\.db'` — в списке только дампы).
Без `sqlite3` — `docker compose stop` вокруг бэкапа (VPN ляжет на время копирования).
Восстановление: остановить контейнер, положить дамп на место живого файла, удалить его
`-wal`/`-shm`, поднять контейнер.

Проверка — учебное восстановление: `restic restore latest --include /var/backups/db-dumps
--target /var/tmp/restore`, затем `sqlite3 /var/tmp/restore/var/backups/db-dumps/x-ui.db
'select remark from inbounds'` и то же для `wg-easy.db` (`select name from clients_table`)
должны показать живые записи. В паспорт — строку «данные VPN в restic, дампы SQLite в
`/var/backups/db-dumps`». `scripts/diagnose.sh` сверяет тома VPN-контейнеров с `PATHS` и
дампы с базами.
