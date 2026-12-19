# Система: автообновления, Ubuntu Pro, время, журнал, swap, образ хостера

## Автоматические обновления безопасности ⭐ (ядро автономности)

**Уже сделано, если** все три условия сразу: `dpkg-query -W -f='${Status}' unattended-upgrades`
даёт `install ok installed`, `systemctl is-enabled apt-daily.timer apt-daily-upgrade.timer` —
дважды `enabled`, и в `/etc/apt/apt.conf.d/20auto-upgrades` стоит `Unattended-Upgrade "1"`.
Одного файла мало: образы хостеров бывают с удалённым пакетом и выключенными таймерами при
лежащем «правильном» конфиге.

Это самый важный шаг для «сервер обслуживает себя сам». Без него дыры в пакетах копятся.

```bash
sudo apt install unattended-upgrades apt-listchanges -y
# Включить неинтерактивно (dpkg-reconfigure без терминала не пройдёт):
echo 'unattended-upgrades unattended-upgrades/enable_auto_updates boolean true' | sudo debconf-set-selections
sudo dpkg-reconfigure -f noninteractive unattended-upgrades
# Таймеры принадлежат пакету apt и могут быть выключены хостером отдельно:
sudo systemctl enable --now apt-daily.timer apt-daily-upgrade.timer
```

Проверь `/etc/apt/apt.conf.d/20auto-upgrades`:
```
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
APT::Periodic::AutocleanInterval "7";
```

В `/etc/apt/apt.conf.d/50unattended-upgrades` (раскомментируй/настрой ключевые строки):
```
// Ставить обновления безопасности (включено по умолчанию; строки ESM в файле не трогай, они
// без подписки просто не действуют):
Unattended-Upgrade::Allowed-Origins {
    "${distro_id}:${distro_codename}-security";
};
Unattended-Upgrade::Remove-Unused-Dependencies "true";
// Автоперезагрузка, если обновление её требует (ядро). Выбери окно с минимумом нагрузки:
Unattended-Upgrade::Automatic-Reboot "true";
Unattended-Upgrade::Automatic-Reboot-Time "04:00";
```

> **Решение «автоперезагрузка»:** `true` = сервер сам перезагрузится ночью при обновлении ядра
> (безопаснее, но возможен короткий даунтайм). `false` = ядро обновится, но reboot ждёт тебя
> (healthcheck из `alerts.md` напомнит). Для одиночного прод-сервера новичку обычно лучше `true`.
> На VPN-сервере ночной reboot рвёт туннели на минуту-две, а с kernel-модулем AmneziaWG
> перезагрузка без собранного под новое ядро модуля оставит сервер без VPN (`wg-easy.md`,
> «Установка kernel-модуля»): решает пользователь.

Проверка — сухой прогон без установки:
```bash
sudo unattended-upgrade --dry-run --debug 2>&1 | tail -20
systemctl list-timers 'apt-daily*'   # таймеры активны?
```
Ожидаемый вывод `list-timers`: две строки, `apt-daily.timer` и `apt-daily-upgrade.timer`, у
обеих заполнено `NEXT`.

> **Не пугайся «обновления есть».** `apt list --upgradable` может показывать несколько
> пакетов и через неделю после включения. Ubuntu раскатывает обновления волнами (phased
> updates), и в dry-run это видно как `adjusting candidate … in allowed origin`. Это норма:
> пакет придёт в свою волну. Проблема только если `list-timers` пуст или растёт число пакетов
> с пометкой `security`.

---

## Ubuntu Pro / ESM (опционально)

Security-патчи для пакетов из `universe` (fail2ban, restic, certbot, часть nginx-модулей) на
LTS приходят только через ESM Apps, то есть с подпиской Ubuntu Pro. Личная подписка
бесплатна на несколько машин, токен — https://ubuntu.com/pro/dashboard. Условия и лимит
машин менялись, сверяй на сайте перед тем, как обещать «бесплатно».

```bash
sudo apt install ubuntu-pro-client -y     # в минимальных образах пакета может не быть
sudo pro attach <TOKEN>
pro status                                # esm-apps и esm-infra — enabled
```

Строки `ESMApps`/`ESM` в `/etc/apt/apt.conf.d/50unattended-upgrades` без подписки просто не
действуют, трогать их не нужно.

---

## Таймзона, лимит журнала и (для маленьких VPS) swap

**Уже сделано, если:** `timedatectl` показывает нужную зону и `synchronized: yes`,
`journalctl --disk-usage` ограничен, `swapon --show` не пуст (или RAM ≥ 2 ГБ).

```bash
sudo timedatectl set-timezone <Region/City>     # напр. Europe/Moscow или UTC

# Лимит системного журнала — иначе на маленьком диске journald разрастётся до гигабайт
sudo mkdir -p /etc/systemd/journald.conf.d
printf '[Journal]\nSystemMaxUse=200M\n' | sudo tee /etc/systemd/journald.conf.d/size.conf
sudo systemctl restart systemd-journald && journalctl --disk-usage

# Swap нужен на VPS с малым RAM (< 2 ГБ), чтобы OOM не убивал сервисы.
# Размер: как RAM, но не больше 2G и не больше 10% диска — на 10-ГБ диске это 1G, не 2G
free -h && df -h /
sudo fallocate -l 1G /swapfile && sudo chmod 600 /swapfile
sudo mkswap /swapfile && sudo swapon /swapfile
grep -q '/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab
echo 'vm.swappiness=10' | sudo tee /etc/sysctl.d/99-swap.conf && sudo sysctl --system
```

Образ хостера бывает уже со swap больше правила (2G на 10-ГБ диске). Уменьшить swap-файл
(имя — из `swapon --show`; fstab не меняется, путь тот же):
```bash
free -m      # занятый swap должен поместиться в available RAM, иначе swapoff упрётся в OOM
sudo swapoff /swapfile && sudo truncate -s 1G /swapfile && sudo mkswap /swapfile && sudo swapon /swapfile
swapon --show
```

**Маленький диск (≤ 20 ГБ) на виртуалке.** Образ хостера ставит `linux-generic` с прошивками
для железа, диагностику ядра, kdump и десктопные демоны: на 10-ГБ диске это ~1.5 ГБ. Агент
предлагает чистку, пользователь решает. Порядок и ловушки (удалить прошивки «в лоб» = ядро
перестаёт обновляться) — в **`small-vps.md`**.

---

## Что блокирует хостер (проверять ДО планирования портов)

Провайдеры режут порты молча, и это меняет план: какие транспорты поднимать, откуда
клонировать репозитории, чем слать алерты. Проверять фактом, а не по документации, на
адресе, который **слушает** проверяемый порт: github.com отвечает только на 22 и 443, и «закрыт»
на 25 или 2083 там ничего не говорит о хостере. `portquiz.net` отвечает на любом TCP-порту:

```bash
for p in 80 22 25 443 587 2083 8443; do
  timeout 4 bash -c "</dev/tcp/portquiz.net/$p" 2>/dev/null && echo "$p открыт" || echo "$p закрыт"
done
```

Закрыт и 80 — недоступен сам portquiz, вывод недействителен: проверить на своём втором
сервере (`nc -l <порт>` там) или `timeout 4 bash -c '</dev/tcp/github.com/22'` для SSH-клонов.
Входящие порты (что режет хостер снаружи) проверяются с другой машины, см. `firewall.md`.

Пример (AdminVPS, Польша): закрыт **исходящий TCP 22** —
`git clone git@github.com:…` не проходит, нужны HTTPS-клоны (важно для `amneziawg-tools`);
закрыт **исходящий SMTP** (25/465/587/2525) — почтовых алертов с сервера не будет,
только HTTPS-API. При этом заявленная в их же статье блокировка UDP 123 на исходящий
NTP не действовала — отсюда правило проверять, а не верить списку.

## Мусор в образе провайдера

Типовые находки на «чистом» VPS, которые стоит убрать до настройки:

- **`networking.service` / `ifup@eth0` в failed** — в образе остался ifupdown со статикой
  (`/etc/network/interfaces`, «Generated by SolusVM»), а интерфейс реально под
  netplan + systemd-networkd. `ifup` падает с `Address already assigned`.
  Лечение: оставить в `interfaces` только `lo` (бэкап оригинала), затем `apt purge ifupdown`.
- **Группы с несуществующим пользователем** (`grpck -r` → `no user <кто-то>`) — след
  удалённого юзера образа. Чистить правкой `/etc/group` и `/etc/gshadow`, потом `groupdel`.
- **Пустые строки в `/etc/shadow`** (`pwck -r` → `invalid shadow password file entry`).
- **`snapd` без единого snap'а** — удаление тянет метапакет `ubuntu-server-minimal`;
  это нормально, но после purge проверить `dpkg -l ubuntu-server ubuntu-minimal
  ubuntu-standard` и что нет пакетов в состоянии `rc`/`iU`.
