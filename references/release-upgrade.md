# Обновление релиза Ubuntu (LTS → LTS)

Читать целиком ДО `do-release-upgrade`. Апгрейд идёт 20–40 минут, меняет ядро, sshd, Docker и
сторонние репозитории — это опасный шаг с гейтом (SKILL.md), и откатить его можно только из
бэкапа или снапшота.

## До апгрейда

- **План возврата.** Свежий снапшот у хостера (и проверено, что из него поднимается) или
  проверенный offsite-бэкап (`backups.md`, учебное восстановление). Без этого — не начинать.
- **Консоль провайдера** открыта и вход в неё проверен (гейт, п. 1). Свой sudo-пользователь,
  пароль и ключ существуют — иначе при проблеме остаётся только VNC без пароля.
- **Место:** `df -h / /boot /var` — апгрейдер просит несколько ГБ на `/` и место под два ядра
  в `/boot`. Мало — `sudo apt-get clean && sudo apt autoremove` (`small-vps.md`).
- **Пакеты в порядке:** `sudo apt update && sudo apt full-upgrade -y`, затем перезагрузка,
  чтобы стартовать с актуального ядра; `dpkg --audit` пусто, `apt-mark showhold` — знать, что
  удержано.
- **Сторонние репозитории поддерживают новый релиз.** Апгрейдер их **выключает**, и после
  апгрейда Docker, PPA Amnezia и прочие останутся на старом релизе или без обновлений. Узнать
  кодовое имя цели (`meta-release` ниже) и проверить, что репозиторий его знает: Docker —
  `curl -sI https://download.docker.com/linux/ubuntu/dists/<codename>/Release | head -1` (200),
  PPA — страница `launchpad.net/~amnezia/+archive/ubuntu/ppa` (есть сборки для `<codename>`).
  Нет — отложить апгрейд или заранее решить, чем заменить (модуль AWG из исходников, `wg-easy.md`).

## Штатный путь

Апгрейд LTS → LTS открывается только с выходом первого точечного релиза (`YY.04.1`), до этого
`do-release-upgrade -c` отвечает «нет доступного апгрейда». Что вышло:
```bash
curl -s https://changelogs.ubuntu.com/meta-release-lts | grep -E "^(Dist|Version|Supported):" | tail -3
grep ^Prompt /etc/update-manager/release-upgrades     # Prompt=lts
sudo do-release-upgrade -c                             # предлагает целевой LTS?
```

Сам апгрейд — **интерактивно в tmux**, в терминале пользователя (он отвечает на вопросы о
конфигах: обычно «оставить текущий», особенно для `sshd_config`):
```bash
ssh -t <alias> 'sudo tmux new -A -s upg'
# внутри tmux:
do-release-upgrade
```
tmux переживает обрыв SSH: переподключиться — та же команда. Апгрейдер предложит открыть
резервный sshd на **1022/tcp** — открывать только для своего адреса
(`sudo ufw allow from <TRUSTED_IP> to any port 1022 proto tcp`) и закрыть после.

## Неинтерактивно (агент) и до выхода `.1`

Если `meta-release` уже показывает новый релиз как `Supported: 1`, а `meta-release-lts` ещё
нет, закрыт именно путь LTS→LTS. Обходить **не через `-d`** (это канал разработки), а через
временный `Prompt=normal`, **сверив цель**: `do-release-upgrade -c` должен предложить ровно
следующий LTS, а не промежуточный релиз. Предложил другой — вернуть `Prompt=lts` и ждать `.1`.

```bash
sudo sed -i 's/^Prompt=lts/Prompt=normal/' /etc/update-manager/release-upgrades
sudo do-release-upgrade -c            # версия = следующий LTS?
# неинтерактивно: на вопросы о конфигах — «оставить текущий»; редирект внутри sudo sh -c,
# иначе лог открывает непривилегированная оболочка и команда падает до апгрейда
sudo tmux new-session -d -s upg "sh -c 'DEBIAN_FRONTEND=noninteractive do-release-upgrade \
  -m server -f DistUpgradeViewNonInteractive > /var/log/upg.log 2>&1'"
sudo tail -f /var/log/upg.log         # лог не в /tmp: на 26.04 это tmpfs, после ребута пропадёт
```

После — вернуть `Prompt=lts`. Неинтерактивный режим может завершиться с `EXIT=0`, оставив
старое ядро до ребута — **перезагрузиться вручную**.

## После апгрейда (обязательно)

- `lsb_release -ds`, `uname -r` — новый релиз и новое ядро.
- **sshd:** `sudo sshd -T | grep -iE '^(permitrootlogin|passwordauthentication|kbdinteractiveauthentication|port) '`.
  Пакет `openssh-server` обновляется, и вернувшийся `PasswordAuthentication yes` не заметен по
  факту «вход по ключу работает». Вход новой сессией по ключу и `sudo`.
- **Сторонние репозитории:** `grep -l 'Enabled: no' /etc/apt/sources.list.d/*.sources` и
  `*.list.distUpgrade` — включить обратно (`Enabled: yes`), в `Suites:` — новое кодовое имя;
  `sudo apt update` без ошибок.
- **Модуль AWG:** `dkms status` — `installed` для нового ядра, `lsmod | grep amneziawg`.
- **Docker и VPN:** `sudo docker ps` — всё Up; сквозная проверка клиентом (`vpn-testing.md`).
- `systemctl --failed` — юниты, сломанные апгрейдом, видны только там.
- UFW и fail2ban активны, бэкап и алерты работают (`checklist.md`, «Контрольная перезагрузка»);
  резервный 1022 закрыт; `scripts/diagnose.sh` без новых `[!!]`.
- В паспорт — дату апгрейда и что меняли.
