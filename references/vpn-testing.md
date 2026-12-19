# Сквозная проверка VPN с рабочей машины

`docker ps` = healthy, `awg show` с `jc:` и открытый порт не доказывают, что туннель работает:
они не могут показать «плохо». Доказательство — клиент, который реально ходит через сервер,
плюс снимок провода. Всё ниже запускается на рабочей машине с Docker (Linux, macOS, Windows с
Docker Desktop), на сервере ничего клиентского не ставится.

Делать после настройки, после каждого обновления VPN и после каждой перезагрузки. Кроме
тестового клиента — хотя бы раз реальным приложением пользователя (телефон, роутер): тестовый
клиент новее и прощает то, что старый клиент не примет.

Критерии «работает»:
1. внешний IP через туннель = IP сервера, и данные идут в обе стороны (скачать файл в
   несколько МБ, `transfer` пира растёт в обе стороны) — хендшейк проходит и там, где
   транспорт теряется;
2. на сервере у пира есть свежий хендшейк;
3. для AmneziaWG с I1 — на проводе видны пакеты с сигнатурой;
4. для Reality — TLS без ключа получает настоящий сертификат target'а;
5. панели открываются с доверенного адреса и закрыты с любого другого.

Тестовых клиентов после проверки удалить (в панели), их ключи с рабочей машины — тоже.

## AmneziaWG: клиент в контейнере

Образ wg-easy уже содержит `awg-quick` и `amneziawg-go` — это готовый клиент. Kernel-модуля
в VM Docker Desktop нет, поэтому `awg-quick` сам поднимет userspace-реализацию.

Конфиг клиента (`.conf` из панели) подготовить:
- убрать строку `DNS` — в контейнере нет `resolvconf`, `awg-quick up` упадёт;
- оставить в `Address` только IPv4 и `AllowedIPs = 0.0.0.0/0` — в Docker Desktop нет IPv6.

```bash
docker run --rm --cap-add NET_ADMIN --device /dev/net/tun \
  --sysctl net.ipv4.conf.all.src_valid_mark=1 \
  --dns 1.1.1.1 \
  -v "$PWD/awg0.conf:/etc/amnezia/amneziawg/awg0.conf:ro" \
  --entrypoint sh ghcr.io/wg-easy/wg-easy:15 -c '
    awg-quick up awg0 || { echo "ТУННЕЛЬ НЕ ПОДНЯЛСЯ"; exit 1; }
    sleep 2
    ip route get 1.1.1.1 | grep -q awg0 || { echo "трафик идёт мимо туннеля"; exit 1; }
    wget -qO- -T 10 http://ifconfig.me/ip; echo
    wget -qO /dev/null -T 30 https://proof.ovh.net/files/10Mb.dat && echo "10 МБ скачано через туннель"
    awg show awg0 | grep -E "latest handshake|transfer"'
```
Без проверки `awg-quick up` и маршрута упавший туннель не заметен: `wget` уйдёт обычным путём
и покажет IP рабочей машины. IP в выводе сравнить с IP сервера, а не «что-то вернулось».

- `--sysctl …src_valid_mark=1` обязателен: `awg-quick` ставит его сам, а в контейнере
  `/proc/sys` только для чтения — `Read-only file system`.
- `--dns 1.1.1.1` обязателен: с `AllowedIPs = 0.0.0.0/0` запросы к внутреннему DNS Docker
  уходят в туннель и теряются — хендшейк есть, а «внешний IP» пустой.
- В образе нет `curl` — `wget` из busybox.

### Клиент для AmneziaWG 3.x

Какие tools/go в образе wg-easy — проверить, а не угадывать по тегу:
`docker run --rm --entrypoint sh ghcr.io/wg-easy/wg-easy:15 -c 'awg --version; amneziawg-go --version'`.
Если там 3.1 — рецепт выше годится и для inbound'а 3.1 (например, встроенного в 3x-ui); 3.0 не
знает ключей 3.1 (`RandomTrailers`, `DisableCookies`). Нужен клиент без образа wg-easy — собрать
свой из последних тегов (`gh api repos/amnezia-vpn/amneziawg-tools/tags --jq '.[0].name'`, то же
для `amneziawg-go`), одного поколения:

```dockerfile
FROM alpine:3 AS build
ARG TOOLS_TAG
ARG GO_TAG
RUN apk add --no-cache linux-headers build-base go git bash && \
    git clone --depth 1 --branch "$TOOLS_TAG" https://github.com/amnezia-vpn/amneziawg-tools.git && \
    git clone --depth 1 --branch "$GO_TAG" https://github.com/amnezia-vpn/amneziawg-go && \
    cd amneziawg-go && make && cd ../amneziawg-tools/src && make
FROM alpine:3
RUN apk add --no-cache bash iproute2 iptables ip6tables wget
COPY --from=build /amneziawg-go/amneziawg-go /usr/bin/amneziawg-go
COPY --from=build /amneziawg-tools/src/wg /usr/bin/awg
COPY --from=build /amneziawg-tools/src/wg-quick/linux.bash /usr/bin/awg-quick
ENTRYPOINT ["sh"]
```
Сборка: `docker build --build-arg TOOLS_TAG=<tag> --build-arg GO_TAG=<tag> -t awg-client .`;
запуск — как выше (`--cap-add NET_ADMIN --device /dev/net/tun --sysctl …src_valid_mark=1 --dns 1.1.1.1`).

### Снимок провода: видна ли сигнатура I1

На сервере, **до** запуска клиента:
```bash
sudo systemd-run --unit=awgcap --collect timeout 60 \
  tcpdump -ni any -c 200 'udp dst port <WG_PORT>' -Z root -w /root/awgtest.pcap
```
После клиента:
```bash
sudo systemctl stop awgcap
sudo tcpdump -nr /root/awgtest.pcap | wc -l                                  # все входящие
sudo tcpdump -nr /root/awgtest.pcap 'udp[8:4]=0xc7000000 and udp[12]=0x01' | wc -l   # с I1
```
Фильтр — для I1 вида `<b 0xc700000001>…` (первые 5 байт полезной нагрузки); под свою сигнатуру
подставить свои байты.

- `tcpdump … &` в `ssh '…'` умирает вместе с сессией (SIGHUP) — отсюда `systemd-run`.
- `-Z root` и файл в `/root`: tcpdump сбрасывает права до пользователя `tcpdump` и не может
  перезаписать файл в sticky-каталоге `/var/tmp` (`Permission denied` в `journalctl -u awgcap`).
- `pkill -f 'tcpdump …'` в той же ssh-команде убивает саму ssh-команду: шаблон совпадает с её
  собственной командной строкой.

## xray: клиент в контейнере

Клиент — официальный `ghcr.io/xtls/xray-core:latest` с SOCKS-входом. Версия клиента должна быть
не ниже минимальной версии Reality сервера (`xray.md`, «Минимальная версия клиента»).

`raw.json` (для XHTTP: `"network": "xhttp"`, `xhttpSettings.path`, без `flow`):
```json
{
  "inbounds": [{"listen": "0.0.0.0", "port": 10808, "protocol": "socks", "settings": {"udp": true}}],
  "outbounds": [{"protocol": "vless",
    "settings": {"vnext": [{"address": "<SERVER_IP>", "port": 443,
      "users": [{"id": "<UUID>", "encryption": "none", "flow": "xtls-rprx-vision"}]}]},
    "streamSettings": {"network": "raw", "security": "reality",
      "realitySettings": {"serverName": "<TARGET>", "fingerprint": "chrome",
        "password": "<PUBLIC_KEY>", "shortId": "<SHORT_ID>", "spiderX": "/"}}}]
}
```
```bash
# --user 0: конфиг с ключами обычно 600, а процесс образа не root — без этого xray сразу выйдет
docker run -d --name xt --user 0 -p 127.0.0.1:18081:10808 -v "$PWD/raw.json:/etc/xray/c.json:ro" \
  ghcr.io/xtls/xray-core:latest run -config /etc/xray/c.json
sleep 2; docker logs xt 2>&1 | tail -3                                     # без ошибок
curl -s -m 15 --socks5-hostname 127.0.0.1:18081 https://ifconfig.me/ip    # = IP сервера
curl -s -m 60 --socks5-hostname 127.0.0.1:18081 -o /dev/null -w '%{size_download}\n' https://proof.ovh.net/files/10Mb.dat
docker rm -f xt
```

`listen: 0.0.0.0` здесь безопасен: это адрес внутри контейнера, наружу проброшен только
`127.0.0.1:18081`.

- Проба с самого сервера тоже годится, но **не с `--network host` и этим конфигом**: SOCKS на
  `0.0.0.0:10808` хоста — открытый прокси для всего интернета. С `--network host` в `raw.json`
  поставить `"listen": "127.0.0.1"`; `curl` — на `127.0.0.1:10808`, адрес в `vnext` — свой публичный IP.
  IP через туннель тогда совпадёт с IP сервера и без туннеля, поэтому различающий гейт другой —
  рост счётчика клиента в xray на объём скачанного через пробу. В образе 3x-ui `xray` не в PATH:
  ```bash
  docker exec 3x-ui sh -c '/app/bin/xray-linux-* api statsquery --server=127.0.0.1:62789 -pattern "user>>>"'
  ```

Маскировка — обычный TLS без ключа Reality должен получить сертификат target'а:
```bash
openssl s_client -connect <SERVER_IP>:443 -servername <TARGET> </dev/null 2>/dev/null | grep ^subject=
```

## Панели: закрыты для чужих

С доверенного адреса — `curl` на порт панели (nginx) отвечает. С любого другого сервера (не из
списка), по IPv4 и, если у сервера есть IPv6, по IPv6:
```bash
for p in 443 2083 <EXTERNAL_UI_PORT> 51821 <PANEL_PORT>; do
  timeout 5 bash -c "</dev/tcp/<SERVER_IP>/$p" 2>/dev/null && echo "$p открыт" || echo "$p закрыт"
done
```
`51821` и `<PANEL_PORT>` (панели на `127.0.0.1`) должны быть закрыты отовсюду, nginx-порт —
открыт только с доверенных.
VPN-порты должны быть открыты, панели — закрыты. Если с чужого сервера закрыто всё — проверка
ничего не доказывает (сервер недоступен целиком), нужен другой источник.

## После перезагрузки

Повторить всё выше после `reboot`: модуль AmneziaWG грузится сам (`/etc/modules-load.d`),
контейнеры поднимаются, правила DOCKER-USER (если используются) восстанавливаются юнитом,
параметры обфускации на месте. Упавшие юниты — `systemctl --failed`.

## Если не работает

**Контейнер не стартует:** `sudo docker logs <container> --tail 100`; порт занят —
`sudo ss -tulnp | grep <PORT>`.

**VPN поднялся, но трафик не идёт:**
```bash
sudo docker exec wg-easy awg show       # есть ли handshake и transfer у пира (в режиме AWG `wg show` пуст)
sudo docker exec wg-easy iptables -t nat -S POSTROUTING   # NAT внутри контейнера wg-easy
sysctl net.ipv4.ip_forward              # = 1 (для VPN на хосте — firewall.md, «NAT и forwarding»)
```
Хендшейка нет — `amneziawg-userspace.md`, «Диагностика: клиент не подключается» (порядок тот
же и для wg-easy: `awg show` → tcpdump с двух сторон → verbose-лог). Хендшейк есть, данных
нет — MTU/MSS (`amneziawg-userspace.md`) и NAT.

**Порт недоступен снаружи:** слушается (`ss -tulnp`)? опубликован (`sudo docker port <ct>`)?
облачный файрвол хостера? входящие блокировки хостера (`base-system.md`)?
