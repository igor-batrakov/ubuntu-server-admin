# fail2ban

**Уже сделано, если:** `sudo fail2ban-client status sshd` показывает jail и счётчики, а в
`/etc/fail2ban/jail.d/` нет других `*.local`, кроме `local.local`.

Два уровня в одном файле:
- **База (уровень 1)** — jail `sshd` с нарастающим баном. Нужен всем.
- **recidive (уровень 3)** — долгие баны повторных нарушителей, отдельные множества nftables.
  Добавлять, когда сервер давно в интернете и в `fail2ban-client status sshd` одни и те же
  адреса возвращаются после бана.

```bash
sudo apt install fail2ban -y
command -v nft || sudo apt install nftables -y   # banaction ниже — nftables
```

## Один файл `/etc/fail2ban/jail.d/local.local`

Выложить файлом (правила для агента в SKILL.md), не `echo | tee`. **Других `*.local` в `jail.d`
не заводить:** файлы читаются по алфавиту, и прочитанный позже заменяет `ignoreip` и параметры
секции целиком, а не дополняет. Свой пакетный `defaults-debian.conf` не трогать.

```ini
[DEFAULT]
# Свои постоянные адреса (дом, офис, VPN-выход). Агент спрашивает пользователя: «С каких
# постоянных адресов ты ходишь на сервер?» — и вписывает все. curl ifconfig.me молча не
# подставлять: за VPN он покажет адрес VPN-сервера, это не единственный адрес. Динамический
# домашний IP не вписывать: по ключу fail2ban не банит (считает только неудачи).
# Только в [DEFAULT]: значение в секции джейла сильнее, и recidive его бы не увидел.
ignoreip = 127.0.0.1/8 ::1 <IP_1> <IP_2>
# nftables, у каждого джейла своё множество. С banaction = ufw бан sshd и бан recidive —
# одно и то же правило «reject from IP», и снятие бана sshd снимает и долгий бан recidive.
banaction = nftables[type=multiport]
banaction_allports = nftables[type=allports, protocol=tcp]
bantime  = 1h
findtime = 30m
maxretry = 4
# Повторный бан длиннее: 1h → 4h → 8h → 16h → … → 7d (bantime × 2^n × factor, потолок maxtime). Без этого бот отсиживает час и возвращается
# (на одном сервере за две недели 25 адресов забанены по 5+ раз). Считает только неудачи.
bantime.increment = true
bantime.factor = 2
bantime.maxtime = 7d

[sshd]
enabled = true
# Образ без rsyslog: /var/log/auth.log нет, и jail с файловым backend падает с «Have not found
# any log file for sshd jail». Пакет 26.04 ставит systemd сам (defaults-debian.conf), явная
# строка — страховка для образов и версий, где это не так.
backend = systemd
# port = <SSH_PORT>   # только если порт SSH сменён
```

`/etc/fail2ban/fail2ban.d/db.local` — история банов не короче самого длинного бана, иначе
нарастание забывает прошлые баны (по умолчанию `dbpurgeage = 1d`: бот, вернувшийся через пару
дней, снова получает 1h). 7d для базы, 90d с recidive:
```ini
[Definition]
dbpurgeage = 7d
```

### recidive (уровень 3) — дописать в тот же `local.local`

```ini
[recidive]
enabled  = true
# Читает файл: fail2ban пишет баны в /var/log/fail2ban.log, не в journald. Без явного
# backend = auto джейл наследует systemd из defaults-debian.conf и молча не видит ни строки.
backend  = auto
logpath  = /var/log/fail2ban.log
banaction = %(banaction_allports)s
# Окно 7d, не 1d: при нарастающем бане sshd третий бан за сутки не наступает — recidive с
# findtime 1d не банит никогда (замерено на 5 серверах: сотни кандидатов, 0 банов).
findtime = 7d
maxretry = 3
# 30d → 60d → 90d. factor 1 обязателен: иначе factor 2 из [DEFAULT] удвоит каждую ступень.
bantime  = 30d
bantime.factor      = 1
bantime.multipliers = 1 2 3
bantime.maxtime     = 90d
```
И `dbpurgeage = 90d` в `db.local`.

Бессрочный бан (`bantime = -1`) не ставить: адреса ботов переходят к другим людям. UDP в
recidive не включать (`protocol=tcp` выше): на UDP-портах VPN-клиенты с мобильных
CGNAT-адресов, общих с ботами.

## Переход со старой схемы

Сервер настроен раньше — в `jail.d` может лежать `sshd.local` (прошлая версия этого скилла),
`jail.local`, `*.local` хостера или другого проекта. Перед тем как класть `local.local`:

```bash
ls /etc/fail2ban/jail.d/ /etc/fail2ban/jail.local 2>/dev/null
sudo fail2ban-client get sshd ignoreip          # что действует сейчас
sudo fail2ban-client get sshd bantime
```

Свои старые файлы (`sshd.local`) — перенести значения в `local.local` (особенно `ignoreip`),
старый файл убрать в `/root/config-bak/`. Чужой файл (другого проекта на сервере) не трогать,
а спросить пользователя: он перебьёт `local.local`, если читается позже по алфавиту.

Меняешь `banaction` на живом сервере (`ufw` → `nftables`) — `sudo systemctl stop fail2ban` со
старым конфигом (снимет старые правила), замена файлов, `start`. Потом `sudo ufw status | grep -c
'by Fail2Ban'` — ноль.

## Применить и проверить

```bash
sudo fail2ban-client -t                 # конфиг собирается
sudo systemctl enable --now fail2ban && sudo systemctl restart fail2ban
sudo fail2ban-client status sshd
sudo fail2ban-client get sshd ignoreip  # свои адреса на месте
# Фильтр реально видит отказы? На свежем сервере нули в status ничего не доказывают:
sudo fail2ban-regex systemd-journal[journalflags=1] 'sshd[mode=normal]' | tail -3
```

Последняя команда прогоняет фильтр по журналу и печатает число совпадений (`Lines: … matched`).
Ноль на сервере, который час стоит в интернете, значит фильтр не видит логи. На 26.04 отказы
пишет `sshd-session`, а не `sshd`, jail ловит их через `_SYSTEMD_UNIT=ssh.service`.
`ERROR ... NOK: ('sshd',)` — jail не поднялся: `sudo journalctl -u fail2ban -n 20`.

С recidive дополнительно:
```bash
# recidive читает файл (а не «No file is currently monitored»):
sudo fail2ban-client get recidive logpath
# Множества раздельные: бан в двух джейлах, снятие из sshd не трогает recidive
sudo fail2ban-client set sshd banip 192.0.2.77; sudo fail2ban-client set recidive banip 192.0.2.77
sudo fail2ban-client set sshd unbanip 192.0.2.77
sudo nft list set inet f2b-table addr-set-recidive | grep -c 192.0.2.77   # 1
sudo fail2ban-client set recidive unbanip 192.0.2.77
```
Через неделю: `sudo fail2ban-client status recidive` — `Total banned` больше нуля, иначе
recidive фиктивный.
