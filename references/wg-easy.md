# AmneziaWG и wg-easy

## Выбор: где живёт AmneziaWG

| Вариант | Когда | Файл |
|---|---|---|
| **wg-easy + kernel-модуль (DKMS)** | KVM/полная виртуализация, есть заголовки ядра, Secure Boot выключен. Быстрее всех на слабом CPU; цена — DKMS при каждом обновлении ядра | этот |
| **wg-easy без модуля** (`OVERRIDE_AUTO_AWG=awg`) | Модуль ставить не хочется или нельзя, но нужен `/dev/net/tun`. wg-easy сам запускает `amneziawg-go` внутри контейнера: панель, клиенты, QR — как с модулем, DKMS и заголовки не нужны; цена — шифрование в userspace (CPU) | этот |
| **`amneziawg-go` на хосте** | Без панели и без Docker; OpenVZ/LXC с `/dev/net/tun`; ARM | `amneziawg-userspace.md` |
| **Встроенный AWG в 3x-ui** | 3x-ui уже стоит, все клиенты умеют 3.1 | `xray.md` |

wg-easy без модуля проверен на стенде (KVM, Ubuntu 26.04, wg-easy 15.5, 19.12.2026): модуля на
хосте нет, в контейнере работает `amneziawg-go wg0`, обфускация 2.0 + I1. Что работает у
тебя: `lsmod | grep amneziawg` на хосте (модуль) и
`sudo docker exec wg-easy sh -c 'ps | grep [a]mneziawg-go'` (userspace).

Как понять, что подходит: `systemd-detect-virt` (`kvm`/`vmware`/`microsoft` — модуль можно;
`openvz`/`lxc` — нельзя), `mokutil --sb-state` (`enabled` — неподписанный DKMS-модуль не
загрузится), `ls /dev/net/tun` (нужен userspace-варианту), `uname -m` (архитектура для сборки).

## Версии протокола

| Версия | Что добавляет (ключи в `[Interface]`) |
|---|---|
| 1.0 | `Jc/Jmin/Jmax` (junk-пакеты), `S1/S2`, статичные `H1–H4` |
| 1.5 | + `I1–I5` — сигнатурные пакеты (CPS), мимикрия под DNS/QUIC/SIP |
| 2.0 | + `S3/S4`, диапазоны `H1–H4` (`H1 = 100-200`) |
| 3.0 | + `HeaderProtectionKey` (генерируется `awg genkey`, требует `S1–S4 ≥ 12`), `ContentPaddingAddition`, таймеры диапазонами |
| 3.1 | + `RandomTrailers`, `DisableCookies` |

Версия конфига определяется по ключам: `HeaderProtectionKey` и другие ключи 3.x → 3.x;
`S3`+`S4` → 2.0; только `I1` → 1.5; ничего из этого → 1.0.

**Совместимость:**
- Новая реализация понимает старые конфиги: нулевое/пустое значение выключает механизм.
- Старый клиент конфиг с ключами 3.x **отвергает**, а несовпадение `HeaderProtectionKey`
  ломает хендшейк молча. Все параметры, кроме `Jc/Jmin/Jmax`, у сервера и клиента
  обязаны совпадать.
- **Поколения `amneziawg-tools` и модуля должны совпадать:** tools 1.0.x с модулем 3.x дают
  `attribute type 14 has an invalid length` ([wg-easy #2723](https://github.com/wg-easy/wg-easy/issues/2723)).
  Со свежим модулем из PPA нужен wg-easy ≥ v15.4.0.

**Что у тебя сейчас — проверять, а не брать из текста** (поддержка меняется каждые
несколько месяцев):
```bash
modinfo -F version amneziawg            # модуль: версия протокола (3.1.…), не номер пакета
dkms status | grep amneziawg            # собран ли под текущее ядро
sudo docker exec wg-easy awg --version  # tools в образе wg-easy
sudo docker exec wg-easy awg show | grep -E 'jc|s3|h1|i1|header'   # что реально включено
gh api repos/wg-easy/wg-easy/releases/latest --jq .tag_name
gh api repos/amnezia-vpn/amneziawg-linux-kernel-module/tags --jq '.[0].name'
gh api repos/amnezia-vpn/amnezia-client/releases/latest --jq .tag_name
```
`scripts/diagnose.sh` показывает уровень обфускации живого интерфейса (`1.0` / `1.5` / `2.0` / `3.x`).

**Пороги, которые важны при выборе** (что-то ломается выше или ниже):
- **Kernel-модуль** с конца 2025 держит 2.0, сборки 2026 — 3.1. Номер пакета `amneziawg-dkms 1.0.0`
  не значит «протокол 1.0» — смотреть `modinfo`.
- **wg-easy ≥ v15.4.0** — в UI ключи до 2.0, в образе tools/go 3.x. **Сам при первом старте
  генерирует 1.0** — поднять вручную (ниже, «Поднять обфускацию»). Нужен `EXPERIMENTAL_AWG=true`.
  Автодетект смотрит только на kernel-модуль: без модуля и без `OVERRIDE_AUTO_AWG=awg` —
  молчаливый откат на обычный WireGuard; с ним — `amneziawg-go` в контейнере.
- **wg-easy ≥ v15.5.0** — в UI ключи 3.1 (`HeaderProtectionKey`, `RandomTrailers`,
  `DisableCookies`, таймеры). Новые поля по умолчанию **пустые** и в конфиг не пишутся: при
  обновлении с 15.4 уровень остаётся прежним, а старый модуль (без 3.x) работает, пока поля
  пусты. Заполнять их — только с модулем 3.1 и когда все клиенты на 3.x. Обновление на 15.5
  **ломает откат одним тегом** — «Ограничения wg-easy v15».
- **3x-ui ≥ v3.7.0** — встроенный AmneziaWG 3.1 без модуля (`xray.md`).
- **Клиент AmneziaVPN** — 3.0 с 5.0.0.5, 3.1 с 5.0.1.5. Self-hosted мастер Amnezia ставит 3.1.
- **Keenetic** — 1.5/2.0 с KeeneticOS 5.1, 3.1 рекомендуется с 5.2. 2.0 + I1 на роутерах работает
  в бою, но серверу нужны свой keepalive к пиру роутера и MSS в SYN-ACK — `keenetic.md`, «AWG 2.0
  на роутере».

**Что выбирать:** уровень интерфейса ограничен самым старым клиентом — один клиент без 3.x
оставляет весь интерфейс на 2.0. Минимум — 2.0 с `I1` для мимикрии (или 1.5, если есть клиенты
без H-диапазонов). 3.x — когда все клиенты (телефоны, ноутбуки, роутеры) на 3.x-реализациях и
это проверено передачей данных на каждом типе устройства.

**Перевод живого сервера с 1.0 — в два шага, разной цены:**
- **1.0 → 1.5 (I1) — без простоя.** I1–I5 у сервера и клиента могут отличаться, сервер с
  параметрами 1.0 принимает I-пакеты клиента как мусор. Задать I1 в wg-easy (интерфейс,
  `userconfig.defaultI1`, клиенты) и переводить клиентов по одному: новый `.conf` на телефон,
  `asc` на роутер. Закрывает главное — сигнатуру хендшейка.
- **1.5 → 2.0 (S3/S4, диапазоны H) — день переключения.** S и H обязаны совпадать у сервера и
  всех клиентов: после смены на сервере все клиенты отваливаются, пока каждому не выдан новый
  конфиг. Модуль с поддержкой 2.0 (`modinfo` выше) обновлять ради 2.0 не нужно.
- **2.0 → 3.x** — тот же «день переключения», плюс модуль и все клиенты 3.x.
- Проверять каждый шаг **передачей данных в обе стороны**, а не хендшейком: хендшейк проходит
  и там, где транспорт теряется (`vpn-testing.md`).

## Установка kernel-модуля AmneziaWG

Выполнить на хосте (не внутри контейнера). Если включён Secure Boot
(`mokutil --sb-state` → `enabled`), неподписанный DKMS-модуль не загрузится; на VPS обычно
выключен.

**Вариант 1 — PPA (официальный путь):**

```bash
sudo apt install -y software-properties-common linux-headers-generic
sudo add-apt-repository -y ppa:amnezia/ppa
apt-cache policy amneziawg-dkms             # Candidate не (none) — пакет для этого релиза есть
sudo apt install -y amneziawg-dkms          # amneziawg-tools нужен, только если awg на хосте
dkms status                                 # amneziawg/<версия>, <ядро>: installed
```

`modinfo -F version amneziawg` показывает версию протокола (`3.1.…`), не номер пакета.
Свежий релиз Ubuntu PPA поддерживает не с первого дня — тогда вариант 2.
Пакет тянет `build-essential`, и тот может подтянуть обновление `libc6` — откатить установку
простым `purge` всего нового потом не получится. DKMS собирает модуль под **каждое** ядро с
заголовками, включая предыдущее (Ubuntu оставляет его как запасное — это полезно).

**Заголовки — метапакетом `linux-headers-generic`** (или парным к установленному
`linux-image-*`: `-virtual`, `-kvm`…), а не `linux-headers-$(uname -r)`. Второй вариант ставит
заголовки только текущего ядра и помечает их «вручную»: после обновления ядра заголовков нового
не будет, DKMS не соберёт модуль, и после перезагрузки AmneziaWG пропадёт. Проверка:
`dpkg -l linux-headers-generic`.

**При уборке диска не удалять** `dkms`, `build-essential`/`gcc`/`make` и метапакет
заголовков. Без них ночное обновление ядра пройдёт, модуль под новое ядро не соберётся, и
после автоперезагрузки AmneziaWG пропадёт. Записать это в паспорт сервера одной строкой.
Переход `linux-generic` → `linux-virtual`, чтобы снять `linux-firmware` (~750 МБ): на 26.04
`linux-headers-virtual` зависит от `linux-headers-generic`, поэтому удаление `-generic`
заголовков вместе с прошивкой сносит весь `linux-virtual`. Ставить `linux-virtual`,
удалять только `linux-generic` и `linux-image-generic`, `linux-headers-generic` не трогать.
Перед удалением прогнать `apt-get -s remove …` и прочитать список.

**Вариант 2 — из исходников** (PPA недоступен для релиза или нужен коммит новее пакета).
Брать тег, не master (`gh api repos/amnezia-vpn/amneziawg-linux-kernel-module/tags --jq '.[0].name'`).
`dkms.conf` лежит в `src/`, поэтому клон репозитория целиком в `/usr/src/amneziawg-<версия>`
не работает (`Could not locate dkms.conf`) — исходники кладёт `make dkms-install`, а версию
для `dkms` берём из того же `dkms.conf`:

```bash
sudo apt install -y dkms git build-essential linux-headers-generic
sudo git clone --branch <TAG> --depth 1 https://github.com/amnezia-vpn/amneziawg-linux-kernel-module /opt/amneziawg-src
cd /opt/amneziawg-src/src && sudo make dkms-install
V=$(sed -n 's/^PACKAGE_VERSION="\{0,1\}\([^"]*\)"\{0,1\}/\1/p' dkms.conf); echo "$V"
sudo dkms add -m amneziawg -v "$V"
sudo dkms build -m amneziawg -v "$V"
sudo dkms install -m amneziawg -v "$V"
```

Этот путь не обновляется сам: для нового тега — `dkms remove -m amneziawg -v <старая> --all`,
затем все шаги заново.

Дальше для обоих вариантов:

```bash
sudo modprobe amneziawg
echo "amneziawg" | sudo tee /etc/modules-load.d/amneziawg.conf
lsmod | grep amneziawg
```

`dkms status` должен показать модуль `installed` для `uname -r`. Если нет — ядро обновилось без
перезагрузки или нет заголовков: `sudo apt upgrade -y`, перезагрузка, снова `dkms status`.

**Перед каждой перезагрузкой** (и ночной автоперезагрузкой) модуль должен быть собран под ядро,
**которое загрузится**, а не только под текущее: самое новое ядро в `/boot` —
`ls -1v /boot/vmlinuz-* | tail -1`, и для его версии в `dkms status` — `installed`.
`scripts/diagnose.sh` это проверяет.

## Настройка wg-easy v15+

**В v15 НЕТ переменных `PASSWORD_HASH`, `WG_HOST`, `WG_DEFAULT_DNS` и т.п.** (это API v14).
С `PASSWORD_HASH` в environment контейнер v15 вообще **откажется стартовать** — это защита
от случайного автообновления с v14. Настройка теперь двумя способами:

1. **Веб-визард** при первом заходе в UI (логин/пароль админа, host, порт, DNS)
2. **Unattended через `INIT_*`-переменные** — применяются только при ПЕРВОМ старте
   (потом всё меняется через Admin Panel в UI)

### docker-compose.yml (пример, v15+)

Тег `:15` — канал обновлений внутри мажорной версии: образ обновляется сам при `pull`. Для
отката нужен digest работающего образа — записать до обновления (`image-updates.md`). Переход
на следующую мажорную версию — только после чтения её release notes.

По официальному compose v15, с тремя отличиями: UI только на `127.0.0.1`,
`OVERRIDE_AUTO_AWG=awg` (с модулем — kernel, без него — userspace в контейнере, но никогда не
обычный WireGuard), `/dev/net/tun` (без модуля на нём работает `amneziawg-go`; с модулем не
мешает) и свой `healthcheck`. Встроенный в образ зовёт `wg show`, а интерфейс
в режиме AWG имеет тип `amneziawg`, и `wg show` его не видит: контейнер навсегда `unhealthy`,
и алерт о нездоровых контейнерах (`alerts.md`) шумит каждый час. Свой проверяет
строки `jc:`/`jmin:`, а не `interface`: `interface` есть и у обычного WireGuard, и тогда
пропажа обфускации оставила бы контейнер `healthy` (тот же признак, что у `gate()` в
`image-updates.md`). Сам healthcheck никому не пишет. `unhealthy` превращается в
сообщение только через проверку `docker ps --filter health=unhealthy` в `healthcheck.sh`
(`alerts.md`). Без неё статус никто не прочитает.

```yaml
services:
  wg-easy:
    image: ghcr.io/wg-easy/wg-easy:15
    container_name: wg-easy
    env_file:
      - /root/.config/wg-easy/init.env   # INIT_* — только на первый старт, потом убрать (ниже)
    environment:
      - EXPERIMENTAL_AWG=true
      - OVERRIDE_AUTO_AWG=awg            # без модуля не откатываться молча на обычный WireGuard
    networks:
      wg:
        ipv4_address: 10.42.42.42
        ipv6_address: fdcc:ad94:bacf:61a3::2a
    volumes:
      - etc_wireguard:/etc/wireguard
      - /lib/modules:/lib/modules:ro
    ports:
      - "<WG_PORT>:<WG_PORT>/udp"
      - "127.0.0.1:51821:51821/tcp"      # панель — только через nginx
    healthcheck:                         # образ проверяет `wg show`, интерфейс amneziawg видит только awg
      test: ["CMD-SHELL", "timeout 5s awg show | grep -qE '(^|[[:space:]])(jc|jmin):' || exit 1"]
      interval: 60s
      timeout: 5s
      retries: 3
    restart: unless-stopped
    devices:
      - /dev/net/tun:/dev/net/tun        # для amneziawg-go, если модуля на хосте нет
    cap_add:
      - NET_ADMIN
      - SYS_MODULE
    sysctls:
      - net.ipv4.ip_forward=1
      - net.ipv4.conf.all.src_valid_mark=1
      - net.ipv6.conf.all.disable_ipv6=0
      - net.ipv6.conf.all.forwarding=1
      - net.ipv6.conf.default.forwarding=1

volumes:
  etc_wireguard:

networks:
  wg:
    driver: bridge
    enable_ipv6: true
    ipam:
      driver: default
      config:
        - subnet: 10.42.42.0/24
        - subnet: fdcc:ad94:bacf:61a3::/64
```

`/root/.config/wg-easy/init.env` (600): `INIT_ENABLED=true`, `INIT_USERNAME`, `INIT_PASSWORD`,
`INIT_HOST=<SERVER_IP>`, `INIT_PORT=<WG_PORT>`, `INIT_DNS=1.1.1.1,8.8.8.8`. Переменные действуют
группами: задал пароль — задай и имя, host, порт. После первого старта: убрать `env_file` из
compose, удалить `init.env`, `docker compose up -d --force-recreate` и проверить, что
переменной больше нет, — **только имена**, полный `docker inspect` выведет и значение пароля:
`sudo docker inspect wg-easy --format '{{range .Config.Env}}{{println .}}{{end}}' | cut -d= -f1 | grep -c INIT_PASSWORD`
→ `0` (`INIT_ENABLED` — дефолт образа, это нормально). Пароль сохранить отдельно, в
`/root/.config/wg-easy/admin.env` (600).

**Порт `<WG_PORT>` — выше `ip_local_port_range`** (`cat /proc/sys/net/ipv4/ip_local_port_range`,
обычно до 60999): порт из диапазона может занять исходящий сокет в момент старта.

**IPv6 оставить включённым, даже если у сервера нет глобального IPv6.** Тогда `::/0` у клиента
уходит в туннель и гасится там; с `DISABLE_IPV6` клиент с родным IPv6 ходит мимо VPN.

## Поднять обфускацию (по умолчанию wg-easy даёт 1.0)

При первом старте wg-easy генерирует только `Jc/Jmin/Jmax/S1/S2` и **статичные**
`H1–H4` — это AmneziaWG 1.0, который ловится блокировками. `S3/S4`, диапазоны H и I1 задаются
отдельно: в UI (Admin → Interface) или через API с Basic-авторизацией админа
(`GET`/`POST /api/admin/interface`, затем `POST /api/admin/interface/restart`; `POST` требует
весь объект интерфейса, поэтому сначала `GET`).

- **S3/S4:** S4 добавляется к каждому пакету данных — не больше запаса MTU. При MTU 1420 и
  транспорте IPv4 пакет занимает 1480 байт, запас 20: `S4 ≤ 20` (например S3 40, S4 12).
  `S1 + 56 ≠ S2`.
- **H1–H4 — непересекающиеся диапазоны** в `[5, 2^31−1]`, например по одному в каждой четверти.
- **I1** — сигнатура CPS (см. `amneziawg-userspace.md`, «Грамматика CPS-тегов»).

**I1 с интерфейса к клиентам НЕ копируется** (в wg-easy I1–I5 у сервера и клиента свои). А пакеты
I шлёт инициатор хендшейка — обычно клиент. Поэтому I1 задать ещё в двух местах: default для
новых клиентов (`userconfig.defaultI1`, `/api/admin/userconfig`) и у уже созданных
(`POST /api/client/<id>`). Проверка — `I1` есть в скачанном `.conf` клиента.

Проверка результата: `docker exec wg-easy awg show wg0` — есть `s3`, `s4`, `h1: <a>-<b>`, `i1`.
`scripts/diagnose.sh` показывает уровень обфускации.
Клиенты со старыми конфигами после смены S/H не подключатся — перевыпустить конфиги.

## Firewall клиентов (wg-easy ≥ v15.3)

Ограничение доступа клиента к конкретным сетям/хостам (аналог per-peer allowedIPs, но через
UI). Настраивается в карточке клиента. Полезно, когда клиент должен видеть только часть сети.

## Ограничения wg-easy v15

- НЕЛЬЗЯ очищать `clients_table.ipv6_address` → невалидный wg0.conf
- НЕЛЬЗЯ очищать `interfaces_table.ipv6_cidr` → краш wg-easy
- Для отключения IPv6 в клиентах: через DB — `default_allowed_ips=["0.0.0.0/0"]`, убрать ip6tables из hooks_table
- **С v15.5.0 откат — только вместе с БД.** Миграция `0009_dusty_prodigy.sql` заменяет `wg0` на
  `{{interface}}` во всех четырёх хуках `hooks_table`. 15.4.0 этого шаблона не знает, подставит
  его как есть, `iptables -i {{interface}}` упадёт, а хуки выполняются под `set -e` — AWG не
  поднимется. Перед обновлением: `docker compose stop` и копия тома целиком; откат — тег **и**
  том. Свои скрипты, которые ищут правила в тексте хуков по `wg0`, после миграции его не найдут.
- `WG_INTERFACE` (v15.5.0) на работающей установке не задавать: без него имя остаётся `wg0`,
  с другим значением wg-easy переименует интерфейс, и всё, что завязано на `wg0`, отвалится.
- **API и пароль админа.** Basic-авторизация (`-H 'Authorization: Basic …'` на `127.0.0.1:51821`)
  **не работает при включённой 2FA** — отказ `401 Session failed`, неотличимый от неверного
  пароля. Учётку передавать скрипту на сервере через stdin, не аргументом. Забытый пароль:
  `docker exec wg-easy cli db:admin:reset --password <новый, ≥12 символов>` (сбрасывает и TOTP);
  на время команды пароль виден в списке процессов хоста.
