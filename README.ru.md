<p align="center">
  <img src="assets/icon.png" width="128" height="128" alt="Иконка ubuntu-server-admin">
</p>

<h1 align="center">ubuntu-server-admin</h1>

<p align="center">
  Скилл для ИИ-агентов, который доводит Ubuntu-сервер от чистого VPS до продакшна.<br>
  Настройка SSH с защитой от потери доступа, бэкапы с проверенным восстановлением, алерты, Docker, апгрейд LTS и VPN по желанию.<br>
  Для Claude Code, Codex, Gemini CLI, Antigravity и других агентов, которые читают скиллы.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Ubuntu%20LTS-24.04%2B-E95420?logo=ubuntu&logoColor=white" alt="Ubuntu LTS 24.04 и новее">
  <img src="https://img.shields.io/badge/agent%20skill-Claude%20Code%20%7C%20Codex%20%7C%20Gemini%20CLI%20%7C%20Antigravity-6b5bd6" alt="Скилл для Claude Code, Codex, Gemini CLI и Antigravity">
  <a href="https://github.com/igor-batrakov/ubuntu-server-admin/commits/master"><img src="https://img.shields.io/github/last-commit/igor-batrakov/ubuntu-server-admin?color=blue" alt="Последний коммит"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="Лицензия MIT"></a>
</p>

<p align="center">
  <a href="README.md">English</a> · <b>Русский</b>
</p>

<p align="center">
  <img src="assets/demo.gif" width="720" alt="Иллюстрация прогона: диагностика с вердиктами, проверки перед правкой SSH с таймером отката, уровень 1, уровень 2 с проверенным восстановлением, уровень 3 с VPN">
</p>

<p align="center"><sub>Иллюстрация типичного прогона, не запись сессии.</sub></p>

Настройка сервера по чеклисту обычно ломается в одних и тех же местах: правило файрвола обрывает
собственную SSH-сессию, бэкап ни разу не восстанавливали, порт Docker открыт в интернет, хотя
`ufw status` показывает обратное. Скилл даёт агенту шаги, проверки и правила безопасности, чтобы
настроить сервер без этих провалов или проверить тот, что уже работает.

Быть администратором не нужно: агент ведёт по шагам и проверяет результат каждого, прежде чем
идти дальше. На сервере — Ubuntu LTS 24.04 или новее, своя машина — любая: Linux, macOS, Windows.

```sh
git clone https://github.com/igor-batrakov/ubuntu-server-admin.git ~/.claude/skills/ubuntu-server-admin
```

Дальше достаточно попросить агента: «настрой новый VPS», «почему Docker-порт открыт при
включённом UFW», «я заперся на сервере». Пути для других агентов — в разделе
[Установка](#установка).

## Что получается

Работа разбита на три уровня, каждый заканчивается проверкой. За уровень 3 берутся, когда база
уже на месте.

| Уровень | Результат | Время |
|---------|-----------|-------|
| **1. Можно оставить включённым** | Вход по SSH только по ключу, root и пароль по SSH не пускают, UFW, автообновления безопасности, fail2ban | около часа |
| **2. Это прод** | Бэкап во внешнее хранилище с проверенным восстановлением и алертом о сбое, алерты в Telegram, Docker и nginx с HTTPS, если нужны, паспорт сервера, контрольная перезагрузка | полдня и неделя наблюдения |
| **3. По потребности** | Ограничение портов Docker (DOCKER-USER), смена порта SSH, fail2ban recidive, апгрейд LTS, автообновление образов с откатом, глубокий аудит, VPN-серверы с панелями за nginx | по задаче |

После уровня 2 сервер обслуживает себя сам: ставит обновления безопасности, делает бэкапы и пишет
в Telegram, когда кончается диск или память, упал сервис, нужна перезагрузка или не прошёл бэкап.

## Как скилл страхует от ошибок

**Проверки перед опасным шагом.** Перед каждым шагом, после которого можно потерять доступ, —
правкой sshd, сменой порта SSH, `ufw enable`, белым списком fail2ban, апгрейдом релиза — агент
убеждается, что консоль провайдера открыта и в ней выполнен вход под root, вторая SSH-сессия жива,
вход по ключу работает из новой сессии, а конфиги скопированы за пределы `/etc`. Для правок SSH и
UFW он ещё до изменения взводит таймер отката: если новая сессия не откроется, через пять минут
сервер сам вернёт прежний конфиг. Апгрейд релиза откатывается только из снапшота или бэкапа,
поэтому их делают заранее. Если всё же заперлись, путь обратно описан в
[`lockout.md`](references/lockout.md).

**Диагностика с вердиктами.** [`scripts/diagnose.sh`](scripts/diagnose.sh) только читает. Каждая
проверка получает `[OK]`, `[!!]` или `[..]`, в конце — план по уровням со ссылками на файлы
`references/`: что закрыть, чтобы сервер можно было оставить включённым, что добавить, чтобы
назвать его продом, и что не так с VPN и опубликованными портами. Бэкапы и мониторинг, настроенные
по-своему, скрипт помечает «своя схема» и не считает ошибкой.

**Правила для агента.** Они закрывают типовые провалы автоматизации. Команды уходят на сервер
скриптом из файла, без многоэтажного экранирования. Результат проверяется по содержимому, а не по
коду возврата. Пароли не проходят через чат: вы вводите их в своём терминале. Версии ПО агент
смотрит в релизах сам и не берёт из текста.

## Быстрый старт: проверить существующий сервер

```sh
git clone https://github.com/igor-batrakov/ubuntu-server-admin.git
scp ubuntu-server-admin/scripts/diagnose.sh user@your-server:/tmp/
ssh -t user@your-server 'sudo bash /tmp/diagnose.sh; rm -f /tmp/diagnose.sh'
```

Вместо `user@your-server` — свой логин и адрес сервера. Скрипт читает `sshd -T`, UFW, sudoers,
таймеры, Docker и опубликованные порты, fail2ban, сертификаты, бэкапы, алерты и VPN, если он есть.
Он находит то, что годами остаётся незамеченным:

- базы и панели в Docker, доступные из интернета в обход UFW;
- новый порт SSH, который так и не применился к `ssh.socket`;
- модуль AmneziaWG, не собранный под ядро, с которым сервер загрузится в следующий раз;
- базы SQLite панелей VPN в бэкапе живым файлом вместо согласованного дампа;
- контейнер wg-easy, который тихо откатился с AmneziaWG на обычный WireGuard.

## Настроить новый сервер

Это сценарий с ведущим агентом в отдельном клоне репозитория. Устанавливать скилл для него не
нужно, а если скилл уже установлен, можно просто попросить агента в чате.

```sh
git clone https://github.com/igor-batrakov/ubuntu-server-admin.git && cd ubuntu-server-admin
cp scenario/SETUP_INFO.example.md SETUP_INFO.md   # заполнить: IP, ключ, что ставить, порты
# запустить агента в этом каталоге и первым сообщением вставить scenario/KICKSTART.md
```

Шаблон по умолчанию ставит оба VPN-сервера. Если VPN не нужен, в `SETUP_INFO.md` поставьте
`INSTALL_AWG=no` и `INSTALL_XRAY=no`. [`AGENTS.md`](AGENTS.md) объясняет агенту, как вести
сценарий (Claude Code читает его через `CLAUDE.md`). `SETUP_INFO.md` лежит в `.gitignore`, реальные
адреса в git не попадут. Паролей в нём нет: пароль хостера и sudo вы вводите сами в отдельном окне
терминала (у shell агента нет TTY), остальные генерируются за вас.

Понадобятся:

- IP сервера и доступ от хостера, в панели хостера — веб-консоль (VNC или serial);
- менеджер паролей;
- свои постоянные IP, если вход в админ-панели нужен только с них;
- домен — только для доверенного HTTPS у сайтов и панелей или для VPN через CDN.

Серверу хватит 1 ГБ RAM и 10 ГБ диска.

## Установка

```sh
# Claude Code
git clone https://github.com/igor-batrakov/ubuntu-server-admin.git ~/.claude/skills/ubuntu-server-admin

# Codex, Gemini CLI и другие агенты, которые читают ~/.agents/skills
git clone https://github.com/igor-batrakov/ubuntu-server-admin.git ~/.agents/skills/ubuntu-server-admin

# Antigravity (CLI, приложение и IDE)
git clone https://github.com/igor-batrakov/ubuntu-server-admin.git ~/.gemini/config/skills/ubuntu-server-admin
```

После перезапуска сессии скилл включается сам, когда запрос касается сервера. Чтобы наверняка,
назовите его: «по скиллу ubuntu-server-admin проверь мой сервер». Обновление — `git pull` в этом
каталоге.

## Что внутри

В [`SKILL.md`](SKILL.md) — правила, проверки перед опасными шагами, диагностика и карта «задача →
файл». Шаги лежат в [`references/`](references):

| Тема | Файл |
|------|------|
| Первый вход, ключи, sudo-пользователь, hardening SSH, смена порта под `ssh.socket` | [`ssh.md`](references/ssh.md) |
| Автообновления, Ubuntu Pro, время, swap, какие порты режет хостер, чистка образа ОС от хостера | [`base-system.md`](references/base-system.md), [`small-vps.md`](references/small-vps.md) |
| fail2ban с нарастающим баном и recidive | [`fail2ban.md`](references/fail2ban.md) |
| UFW, порты VPN и панелей, NAT, Docker в обход UFW, DOCKER-USER | [`firewall.md`](references/firewall.md) |
| Docker, nginx + HTTPS, reverse proxy для панелей | [`docker-nginx.md`](references/docker-nginx.md) |
| Алерты в Telegram; бэкапы restic с восстановлением и данными VPN | [`alerts.md`](references/alerts.md), [`backups.md`](references/backups.md) |
| Финальный чеклист и перезагрузка; паспорт сервера; «я заперся» | [`checklist.md`](references/checklist.md), [`passport.md`](references/passport.md), [`lockout.md`](references/lockout.md) |
| Автообновление Docker-образов с откатом | [`image-updates.md`](references/image-updates.md) |
| Апгрейд LTS → LTS | [`release-upgrade.md`](references/release-upgrade.md) |
| Аудит: Lynis, ssh-audit, Trivy | [`audit.md`](references/audit.md) |
| AmneziaWG через wg-easy (с модулем ядра и без), версии протокола 1.0–3.1 | [`wg-easy.md`](references/wg-easy.md) |
| AmneziaWG на `amneziawg-go` без панели; «клиент не подключается» | [`amneziawg-userspace.md`](references/amneziawg-userspace.md) |
| Xray через 3x-ui: VLESS + Reality, XHTTP, TLS через CDN | [`xray.md`](references/xray.md) |
| VPN на роутерах Keenetic | [`keenetic.md`](references/keenetic.md) |
| Сквозная проверка VPN клиентами в Docker | [`vpn-testing.md`](references/vpn-testing.md) |

Скрипты в [`scripts/`](scripts):

| Скрипт | Что делает |
|--------|------------|
| `diagnose.sh` | Диагностика всех уровней, только чтение: вердикты и план |
| `ssh-restore.sh` | Возвращает конфиг sshd из бэкапа целиком; его вызывает таймер отката |
| `sudo-temp-on.sh` | Временный sudo без пароля, который сам снимается по таймеру, — чтобы агент работал сам |
| `set-passwords.sh` | Запускается на вашем компьютере: генерирует пароли root и sudo-пользователя и ставит их по SSH, мимо чата |
| `restic-env.sh`, `tg-setup.sh` | Кладут секреты restic и токен Telegram-бота на сервер, тоже мимо чата |

## Где проверено

Серверы на Ubuntu 26.04 с 1 vCPU и 1 ГБ RAM. Уровни 1–2 пройдены на нескольких серверах. В
сентябре 2026 года по скиллу с нуля поднят VPN: AmneziaWG через wg-easy и Xray через 3x-ui (RAW и
XHTTP с Reality), сквозная проверка клиентами и повтор после перезагрузки. В декабре 2026 года
заново проверены порядок отката SSH и wg-easy без модуля ядра. Даты и версии компонентов каждого
прогона — в [`CHANGELOG.md`](CHANGELOG.md).

## Версии компонентов

VPN-серверы и инструменты аудита (AmneziaWG, wg-easy, Xray, 3x-ui, Lynis, Trivy) выходят часто,
поэтому скилл не обещает «актуальную версию». Перед установкой и обновлением агент сам смотрит
последние релизы (раздел «Версии» в `SKILL.md`), а в тексте остаются пороги совместимости и
известные поломки. Нашли устаревшее —
[откройте issue](https://github.com/igor-batrakov/ubuntu-server-admin/issues/new/choose) с
версией и выводом команды.

## Вопросы

**Можно ли без агента?** Да. `SKILL.md` и `references/` — обычный Markdown с командами, у каждого
раздела есть проверка «уже сделано, если…».

**У меня стоял `new-vps-setup`.** С версии 2.0
[new-vps-setup](https://github.com/igor-batrakov/new-vps-setup) входит в этот скилл, его история до
объединения осталась в своём репозитории. Удалите каталог старого скилла, чтобы агенту не пришлось
выбирать между двумя.

**Какой хостинг подойдёт?** Любой VPS с Ubuntu LTS 24.04 или новее и веб-консолью. Без консоли
проверкам перед опасными шагами не на что опереться, и агент остановится до правки SSH.

## Как помочь проекту

Полезнее всего отчёты с живых серверов: что не сработало, на какой версии Ubuntu и компонента, с
выводом команды. Issue и pull request принимаются на русском и английском. Перед правкой самого
скилла прочитайте раздел «Если ты правишь сам скилл» в [`AGENTS.md`](AGENTS.md).

## Лицензия

[MIT](LICENSE) © 2026 Igor Batrakov
