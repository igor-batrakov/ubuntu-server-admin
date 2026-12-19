# Изменения

## 2026-12-19 — 2.0: один скилл вместо двух, актуализация по ревью Codex и agy

**new-vps-setup влит сюда.** Базовая настройка (уровни 1–2) и VPN (уровень 3) жили в двух
скиллах с повторами и расхождениями: разный `00-hardening.conf`, конфликт `jail.d/sshd.local` и
`local.local`, два `diagnose.sh` в одном `/tmp`. Теперь один скилл, история new-vps-setup до
объединения — в его репозитории (последний коммит `73750e6`).

- **Структура.** `SKILL.md` (1212 → ~370 строк) — правила, гейт, диагностика, маршрут «задача →
  файл». Шаги — в `references/` по темам: `ssh`, `base-system`, `fail2ban`, `firewall`,
  `docker-nginx`, `alerts`, `backups`, `checklist`, `passport`, `lockout`, `small-vps`,
  `wg-easy`, `keenetic` и прежние `xray`, `amneziawg-userspace`, `vpn-testing`,
  `image-updates`, `release-upgrade`, `audit`.
- **Для любого агента.** `AGENTS.md` вместо сценария в `CLAUDE.md` (тот — `@AGENTS.md`),
  формулировки без инструментов одного агента, пути относительно каталога скилла, команды для
  Linux/macOS/Windows.
- **Версии — проверкой.** Снимки «на сентябрь 2026» заменены командами (`gh api …/releases/latest`,
  `modinfo`, `docker exec … --version`); в тексте остались пороги совместимости и известные
  поломки. Найденное устаревшее: Keenetic умеет AWG 3.1 с KeeneticOS 5.2, последний Lynis —
  3.1.7 (не 3.1.8).
- **Проверено заново 19.12.2026** (Ubuntu 26.04.1, systemd 259, OpenSSH под `ssh.socket`):
  drop-in в `sshd_config.d` без `reload` на новое подключение **не** действует — гейт: таймер →
  файл → `sshd -t` → `reload`; таймер `--on-active` перевзводится каждым `daemon-reload`,
  `--on-calendar` нет, время — в UTC; wg-easy 15.5 с `OVERRIDE_AUTO_AWG=awg` работает **без
  kernel-модуля** (`amneziawg-go` в контейнере, 2.0 + I1) — описан как вариант.
- **Ошибки в командах, исправлены:** проверка портов хостера через github.com (25/587/2083 всегда
  «закрыт») → portquiz.net; запись в `/etc/sysctl.conf`, которого на 26.04 нет → `sysctl.d`;
  интерактивный `adduser`; юнит DOCKER-USER без `enable`, бессмысленное правило UFW для
  `172.17.0.0/16`, IPv6 без списка доверенных; разные пути сертификатов 3x-ui; acme.sh без явного
  CA (по умолчанию ZeroSSL); проба xray с `--network host` открывала SOCKS всему интернету;
  `"network": "tcp"` и отсутствие `--user 0` в пробе; `git clone` без URL и сборка только под
  amd64; полный `docker inspect` для проверки `INIT_PASSWORD` печатал пароль; пароль 3x-ui в
  аргументе команды; режим B: файл NOPASSWD мог появиться без таймера; `restart ssh` вместо
  `reload` и без `KbdInteractiveAuthentication no`.
- **Автообновление образов:** блокировка, согласованный бэкап (stop), проверка `pull`/`up`,
  откат с проверкой образа и гейта; прежний пример при упавшем `up` писал «обновлён». Шесть
  сценариев прогнаны на заглушке Docker. По умолчанию для VPN — уведомление и ручное
  обновление.
- **Панели VPN по умолчанию на `127.0.0.1`** за nginx (один шаблон, без слепого принятия
  самоподписанного сертификата); DOCKER-USER — запасной путь.
- **fail2ban:** один `local.local` для базы и recidive, переход со старого `sshd.local`.
- **Бэкап данных VPN:** дампы SQLite только существующих баз, с ожиданием блокировки и атомарно.
- **Апгрейд LTS:** план возврата, интерактивный путь по умолчанию, `Prompt=normal` только со
  сверкой цели, сторонние репозитории (Docker, PPA Amnezia) включаются обратно.
- **diagnose.sh** — один на все уровни, план по уровням 1/2/3 со ссылками на файлы. Новое:
  уровень AWG 3.x, DKMS под ядро следующей загрузки, ip6tables, порт панели из `XUI_PORT`,
  «ограничено DOCKER-USER» только при REJECT/DROP, слушатель SSH — именно sshd, конфликт
  `*.local` fail2ban, контейнеры без лог-ротации, скрипт бэкапа — из юнита, дамп SQLite — по
  каждой базе. Прогнан на двух серверах.

## 2026-11-09 — fail2ban: nftables, recidive, который реально банит

Схема выкачена и проверена на 7 серверах флота: эффективные значения через `fail2ban-client get`,
живой тест на `192.0.2.77`.

- Раздел 1, «fail2ban»: один `jail.d/local.local` вместо `local.conf`. Файл, прочитанный позже,
  заменяет `ignoreip` целиком, поэтому `ignoreip` задаётся только в `[DEFAULT]`.
- `banaction = nftables`, у каждого джейла своё множество. С `ufw` бан sshd и бан recidive были
  одним правилом, и снятие 6-часового бана снимало 30-дневный.
- recidive: явные `backend = auto` и `logpath = /var/log/fail2ban.log`. Без них джейл наследует
  `systemd` из `defaults-debian.conf` и не видит ни строки. Окно 7d вместо 1d: при нарастающем
  бане sshd третий бан за сутки не наступает, и на 5 серверах recidive не забанил ни разу. Бан
  30d → 60d → 90d (`bantime.factor = 1`, `bantime.multipliers = 1 2 3`, `maxtime = 90d`).
- `fail2ban.d/db.local`: `dbpurgeage = 90d`. При умолчании 1d ступени нарастания сбрасывались
  через сутки.
- Проверки: `fail2ban-client -t`, `get recidive logpath`, раздельность множеств тестовым адресом,
  через неделю `Total banned` у recidive больше нуля. Бессрочный бан и UDP в recidive не ставить.
- `scenario/KICKSTART.md`, шаг 2: ссылка на новую схему.

## 2026-10-29 — wg-easy v15.5.0: откат только с БД, API и пароль админа

Обновление живого сервера 15.4.0 → 15.5.0 (Ubuntu 24.04, kernel-модуль из git за март 2026,
AWG 1.0), выводы сверены с исходниками тегов.

- Раздел 4, «Кто что поддерживает»: v15.5.0 даёт в UI ключи 3.1 и несёт tools/go 3.1. Новые поля
  пустые и в конфиг не пишутся, поэтому обновление уровень обфускации не меняет. Старый модуль
  работает, пока поля 3.x пусты.
- «Ограничения wg-easy v15»: миграция 0009 заменяет `wg0` на `{{interface}}` в хуках, и откат на
  15.4.0 одним тегом роняет AWG (`set -e`). Откат — тег и том вместе. `WG_INTERFACE` на работающей
  установке не задавать: wg-easy переименует интерфейс.
- Там же: Basic-авторизация API не работает при 2FA (`401 Session failed`, как при неверном
  пароле). Сброс пароля — `cli db:admin:reset --password`.
- Pitfalls: пункт 19 про откат.
- `references/vpn-testing.md`: образ 15.5.0 годится как клиент AWG 3.1. Клиент xray с конфигом 600
  молча выходит (`exit=23`) — нужен `--user 0`. При пробе с самого сервера гейт — рост счётчика
  клиента в xray, а не IP.

## 2026-09-29 — данные VPN в ежедневном бэкапе, строгий healthcheck, DKMS при уборке

Находки аудита стенда vdsina-ned-2, проверены на нём же.

- **Данные VPN не попадали в ежедневный бэкап.** Раздел 6: новый шаг «Данные VPN — в
  ежедневный бэкап» с путями для `PATHS` в `backup-now` (new-vps-setup), дампами SQLite через
  `.backup` (`x-ui.db` в WAL: основной файл 4 КБ, данные в `-wal`), `--exclude` живых файлов
  (проверено `restic --dry-run`) и учебным восстановлением. Отмечено, что локальный tar
  от гибели диска не спасает.
- `diagnose.sh`: секция «Данные VPN в бэкапе» сверяет тома VPN-контейнеров на запись с `PATHS`
  и наличие дампа для SQLite (проверено на стенде: OK на рабочем `backup-now`, `[!!]` на
  копиях без тома и без `.backup`).
- Healthcheck wg-easy проверяет `jc:`/`jmin:`, а не `interface`: `unhealthy` теперь значит и
  «пропала обфускация». Сказано, что без проверки `health=unhealthy` в `healthcheck.sh`
  (new-vps-setup, раздел 5) статус никто не читает.
- DKMS: при уборке диска не удалять `dkms`, компилятор и метапакет заголовков. На 26.04
  `linux-headers-virtual` зависит от `linux-headers-generic`, и при переходе на
  `linux-virtual` его не трогать.
- Не внесено: `DEBUG` пустым в compose wg-easy. Дефолт образа даёт ~70 строк в сутки, в том
  числе `CMD` с командами `awg-quick`, которые нужны для диагностики.

## 2026-09-28 — wg-easy в режиме AWG вечно unhealthy

- Встроенный healthcheck образа wg-easy:15 зовёт `wg show`, а интерфейс с
  `OVERRIDE_AUTO_AWG=awg` имеет тип `amneziawg` и виден только `awg show`. Контейнер
  всегда `unhealthy`. В compose-пример добавлен свой `healthcheck` на `awg show`
  (проверено на стенде vdsina-ned-2: `healthy`), в диагностике `wg show` заменён на `awg show`.
- Раздел 0: `sudo wg show` на хосте ничего не показывал — `wg0` у wg-easy живёт в сети
  контейнера. Заменён на `docker exec wg-easy awg show`.

## 2026-09-26 — живой прогон VPN на Ubuntu 26.04 (1 vCPU, 1 ГБ)

Поднят AmneziaWG + xray на чистом после new-vps-setup сервере строго по скиллу; всё, что
не сработало или сработало не так, внесено.

- **wg-easy генерирует AWG 1.0.** Новый подраздел «Поднять обфускацию до 2.0»: S3/S4 с расчётом
  по MTU, непересекающиеся диапазоны H, I1; I1 с интерфейса к клиентам не копируется — задавать
  в `userconfig.defaultI1` и у существующих клиентов (API wg-easy).
- Compose wg-easy по официальному v15 (IPv6-сеть, `/lib/modules`), `OVERRIDE_AUTO_AWG=awg`,
  `INIT_*` через `env_file` с удалением после первого старта.
- Заголовки ядра — метапакетом `linux-headers-generic`: с `linux-headers-$(uname -r)` после
  обновления ядра DKMS не соберёт модуль.
- nginx: объявление `limit_req_zone` (без него `nginx -t` падает), убрать default-сайт,
  `X-Forwarded-*`.
- DOCKER-USER: проверенный скрипт со своей цепочкой и юнитом `PartOf=docker.service`;
  `--ctdir ORIGINAL` обязателен — без него режутся ответы контейнера.
- xray: `dl.google.com` отвечает редиректом — убран из рекомендаций; в скане подсети VPS
  половина «соседей» — чужие Reality-серверы, фильтр по A-записи; 3x-ui 3.8: `XUI_PORT`,
  `XUI_INIT_WEB_BASE_PATH`, смена логина из контейнера, API с Bearer-токеном, `tgId` — число.
- Новый `references/vpn-testing.md`: клиенты AmneziaWG и xray в Docker, снимок I1 на проводе,
  проверка панелей снаружи, повтор после перезагрузки.
- `diagnose.sh`: уровень обфускации AWG (1.0 / 1.5 / 2.0 + I1), правила во вложенных цепочках
  DOCKER-USER, ловушка без `--ctdir`.
- Примеры портов в SETUP_INFO — выше `ip_local_port_range`.

## 2026-09-26 — scripts/diagnose.sh

- Read-only диагностика уровня 3 с вердиктами `[OK]`/`[!!]`/`[..]` и номером раздела: порт SSH
  vs `ssh.socket`, таймеры отката и временный NOPASSWD, Docker-порты в обход UFW (с учётом
  DOCKER-USER, включая `--ctorigdstport`; громко — только панели и БД), лог-ротация Docker,
  kernel-модуль / DKMS / заголовки / amneziawg-go, обфускация на интерфейсах (`jc`, `i1`),
  несовпадение поколений tools и модуля, wg-easy (v14, `INIT_PASSWORD`, откат на обычный
  WireGuard, открытая панель), xray в Docker без своего конфига, 3x-ui на 2053,
  предупреждения xray из логов, кратко — автообновления, fail2ban, nginx.
- Обкатан на шести серверах с разными связками (wg-easy v14/v15, kernel-модуль,
  amneziawg-go, 3x-ui 3.7/3.8, Ubuntu 22.04/24.04/26.04); ложные срабатывания исправлены.
- `references/xray.md`: минимальная версия клиента Reality по умолчанию — v26.3.27.
- Шаблон issue «Устарело или не сработало».

## 2026-09-26 — публичный релиз

Репозиторий открыт. Структура приведена к виду «корень = скилл», как у
[new-vps-setup](https://github.com/igor-batrakov/new-vps-setup).

- Скилл в корне: установка одной командой `git clone … ~/.claude/skills/ubuntu-server-admin`.
  Сценарий первичной настройки (`KICKSTART.md`, `SETUP_INFO.example.md`) — в `scenario/`.
- Редко нужные разделы вынесены из `SKILL.md` в `references/`: апгрейд LTS
  (`release-upgrade.md`), автообновление Docker-образов (`image-updates.md`), аудит
  (`audit.md`). `SKILL.md` загружается целиком при каждой активации — стал на треть короче.
- Описание в frontmatter переписано с перечня ключевых слов на круг задач с границей
  относительно new-vps-setup.

### xray (`references/xray.md`)

- Исправлено: XHTTP + Reality через CDN не работает (CDN завершает TLS, Reality требует
  прямого соединения). Добавлен вариант XHTTP + TLS на своём домене через CDN, совет по
  миграции с WebSocket исправлен.
- Исправлено: в Docker-образе xray конфиг читается из `/usr/local/etc/xray`; прежний пример
  монтировал в `/etc/xray`, и контейнер стартовал без конфига. Подкоманды `uuid`/`x25519`
  вызываются без лишнего `xray`.
- Reality: `target` вместо `dest`, `raw` вместо `tcp`, `password` вместо `publicKey`; выбор
  target (та же ASN, RealiTLScanner; не microsoft/apple/сайты за Cloudflare).
- 3x-ui 3.x: переезд API в 3.3.0, автомиграции БД, `admin`/`admin` в Docker-образе.
- Клиенты: AmneziaVPN 5.x умеет xray, NekoRay заменён на Throne.

### AmneziaWG

- Ubuntu 26.04 поддерживается: kernel-модуль из PPA ставится и грузится на ядре 7.0
  (проверено на 26.04.1).
- Исправлено: установка модуля из исходников клонировала репозиторий в `/usr/src` целиком и
  падала на `dkms add` (`Could not locate dkms.conf`) — теперь через `make dkms-install`.
- Раздел о версиях переписан: протокол 1.0–3.1, кто что поддерживает (модуль, amneziawg-go,
  wg-easy v15.4, клиент AmneziaVPN, Keenetic), совместимость поколений tools и модуля.

### Базовые шаги под Ubuntu 26.04

- Drop-in sshd — `00-hardening.conf` (first match wins над `50-cloud-init.conf`).
- Таймеры отката — `--on-calendar` вместо `--on-active` (тот перевзводится каждым
  `daemon-reload`).
- fail2ban: полный `jail.d` с `backend = systemd` для sshd, проверка через `fail2ban-regex`.
- unattended-upgrades: проверка пакета, таймеров и конфига сразу, включение без TTY.
- sudo для агента: режимы A (пользователь запускает скрипт сам) и B (временный NOPASSWD
  с таймером); пароли — только в отдельном окне терминала.
- sudo-rs, `/tmp` в tmpfs, `ufw --force enable`, бэкапы конфигов вне `*.d`, `sshd -T -C`
  при блоках `Match`.
