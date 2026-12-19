# Файрвол: UFW, порты VPN и панелей, forwarding, Docker и DOCKER-USER

## UFW — уровень 1 ⚠️ гейт обязателен

**Уже сделано, если:** `sudo ufw status verbose` показывает `Status: active` и
`Default: deny (incoming), allow (outgoing)`.

Принцип: **закрыто всё, открыто только нужное.** Сначала разреши SSH, иначе запрёшь себя.
Перед `ufw enable` — гейт из SKILL.md: вторая сессия, консоль провайдера, таймер `ufw-rollback`.

```bash
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw allow 22/tcp comment 'SSH'      # ВАЖНО: до enable! Если порт сменил — свой порт
sudo ufw show added                      # правило SSH в списке? (status при выключенном UFW его не покажет)
sudo ufw --force enable                  # --force: без терминала вопрос «Proceed (y|n)?» молча отменяет включение
sudo ufw status verbose
```
Ожидаемый вывод (начало):
```
Status: active
Logging: on (low)
Default: deny (incoming), allow (outgoing), disabled (routed)
```
Новая сессия входит → `sudo systemctl stop ufw-rollback.timer`.

Для веб-сервера добавь HTTP/HTTPS:
```bash
sudo ufw allow 80/tcp comment 'HTTP'
sudo ufw allow 443/tcp comment 'HTTPS'
```

**Админки/дашборды/метрики — только доверенным IP, не «всем»:**
```bash
sudo ufw allow from <TRUSTED_IP> to any port <ADMIN_PORT> proto tcp comment 'admin panel'
```
Это работает для сервисов, которые слушает сам хост (nginx, sshd). Для портов, опубликованных
Docker, UFW не действует — раздел «Docker обходит UFW» ниже.

> **Никогда не используй `sudo ufw reset`** — он сбросит все правила, включая SSH.

У провайдера бывает свой облачный файрвол (панель хостера) — он стоит перед UFW. Порт открыт в
UFW, а снаружи не отвечает — проверь там.

## Порты VPN — открыты для всех

```bash
sudo ufw allow <WG_PORT>/udp comment 'AmneziaWG'
sudo ufw allow 443/tcp comment 'xray Reality'
sudo ufw allow 2083/tcp comment 'xray XHTTP Reality'
sudo ufw allow 8443/tcp comment 'xray XHTTP/WS + TLS'   # только если есть домен
```
Если VPN в Docker (wg-easy, 3x-ui), эти правила ничего не открывают и не закрывают — Docker
публикует порты в обход UFW. Они нужны как документация того, что открыто намеренно, и на
случай переноса сервиса на хост.

## Админ-панели VPN — на 127.0.0.1 за nginx

Панели wg-easy и 3x-ui публикуются только на `127.0.0.1`, наружу их отдаёт nginx с HTTPS
(`docker-nginx.md`, «Reverse proxy для панелей»). Порт nginx — обычный хостовый сервис, UFW
для него работает:
```bash
sudo ufw allow from <TRUSTED_IP> to any port <EXTERNAL_UI_PORT> proto tcp comment 'panel'
# Из туннеля этого же сервера (иначе клиент с «весь трафик в VPN» до панели не достучится):
sudo ufw allow from <TUNNEL_SRC> to any port <EXTERNAL_UI_PORT> proto tcp comment 'panel VPN'
```
`<TUNNEL_SRC>` — с какого адреса запрос из туннеля приходит на хост: подсеть клиентов для VPN
на хосте, адрес контейнера для wg-easy в Docker (`docker-nginx.md`, «Панель недоступна через
VPN этого же сервера»). Альтернатива без открытого порта вовсе — `ssh -L <port>:127.0.0.1:<port> <alias>`
(в `00-hardening.conf` для этого `AllowTcpForwarding local`).

Публиковать панель на `0.0.0.0` и закрывать через DOCKER-USER (ниже) — запасной вариант.

## NAT и forwarding — только для VPN на хосте

wg-easy и 3x-ui в Docker делают NAT сами, внутри своей сети; Docker сам включает
`ip_forward`. Этот раздел нужен, когда VPN-интерфейс живёт на хосте (`amneziawg-go`,
`amneziawg-userspace.md`).

`/etc/sysctl.d/99-vpn.conf` (на 26.04 `/etc/sysctl.conf` нет, пишем только в `sysctl.d`):
```
net.ipv4.ip_forward=1
net.ipv4.conf.all.send_redirects=0
```
```bash
sudo sysctl --system && sysctl net.ipv4.ip_forward     # = 1
```

В `/etc/ufw/before.rules` — NAT **перед** `*filter` и разрешение форвардинга внутри `*filter`
(цепочки UFW Docker не трогает, правила из `PostUp` после загрузки Docker пересобрал бы):
```
*nat
:POSTROUTING ACCEPT [0:0]
-A POSTROUTING -s <VPN_SUBNET> -o <MAIN_INTERFACE> -j MASQUERADE
COMMIT
```
```
# внутри *filter, рядом с остальными ufw-before-forward:
-A ufw-before-forward -i <VPN_IF> -o <MAIN_INTERFACE> -j ACCEPT
-A ufw-before-forward -i <MAIN_INTERFACE> -o <VPN_IF> -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
```
`sudo ufw reload`, проверка: `sudo iptables -t nat -S POSTROUTING | grep <VPN_SUBNET>` и
передача данных с клиента (`vpn-testing.md`). MASQUERADE — только для своей подсети: правило
на весь трафик заденет Docker и соседние VPN.

## Docker обходит UFW

Порт, проброшенный как `-p 8080:8080`, **доступен из интернета, даже если UFW его не разрешал.**
Безопасные варианты:
- Биндить только на localhost: `-p 127.0.0.1:8080:8080` (доступ только через nginx/SSH-туннель).
- Не пробрасывать порты БД наружу вообще — общаться по имени сервиса внутри docker-сети.

Проверка: `sudo ss -tlnp | grep -v 127.0.0.1` — в списке не должно быть портов приложения и БД.
Снаружи, с другой машины: `timeout 5 bash -c '</dev/tcp/<SERVER_IP>/<PORT>' && echo ОТКРЫТ`.

## DOCKER-USER — когда порт контейнера нужен наружу, но не всем

Для VPN-портов публикация всем — норма. Для панелей, баз и метрик — запасной путь, если
`127.0.0.1` + nginx не подходит. Работает только с iptables-бэкендом Docker (по умолчанию):
`sudo docker info 2>/dev/null | grep -i 'firewall backend'` — `nftables` значит цепочки DOCKER-USER
нет, остаётся только `127.0.0.1`.

Ставить **до** первого старта контейнера. Остаётся окно в секунды при каждом старте Docker:
контейнеры с `restart:` поднимаются вместе с демоном, а юнит ниже — сразу после него. Поэтому
для панелей основной путь всё же `127.0.0.1`.

`/usr/local/sbin/docker-user-acl.sh` (root:755) — своя цепочка, повторный запуск не плодит дубли:
```bash
#!/bin/bash
set -u
PORTS="<PANEL_PORT>"               # опубликованные порты, через пробел
TRUSTED="<IP_1> <IP_2>"            # IPv4 доверенных
TRUSTED6=""                        # IPv6 доверенных; пусто — по IPv6 порт закрыт для всех
for ipt in iptables ip6tables; do
  command -v $ipt >/dev/null || continue
  list=$TRUSTED; [ $ipt = ip6tables ] && list=$TRUSTED6
  $ipt -N PANEL-ACL 2>/dev/null
  $ipt -F PANEL-ACL
  for p in $PORTS; do
    for ip in $list; do $ipt -A PANEL-ACL -p tcp -s "$ip" -m conntrack --ctdir ORIGINAL --ctorigdstport "$p" -j RETURN; done
    $ipt -A PANEL-ACL -p tcp -m conntrack --ctdir ORIGINAL --ctorigdstport "$p" -j REJECT --reject-with tcp-reset
  done
  $ipt -C DOCKER-USER -j PANEL-ACL 2>/dev/null || $ipt -I DOCKER-USER -j PANEL-ACL
done
```

- `--ctorigdstport` — опубликованный порт **до** DNAT; `--dport` в FORWARD видит уже порт
  внутри контейнера и при несовпадении портов молча не срабатывает.
- **`--ctdir ORIGINAL` обязателен.** Без него REJECT совпадает и с **ответами** контейнера
  (источник 172.x не из списка доверенных): панель не открывается даже с разрешённого адреса.

Юнит `/etc/systemd/system/docker-user-acl.service` — правила переприменяются при каждом
рестарте Docker и после перезагрузки:
```ini
[Unit]
Description=DOCKER-USER ACL for published admin panels
After=docker.service
Requires=docker.service
PartOf=docker.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/docker-user-acl.sh

[Install]
WantedBy=docker.service
```
```bash
sudo chmod 755 /usr/local/sbin/docker-user-acl.sh
sudo systemctl daemon-reload && sudo systemctl enable --now docker-user-acl.service
sudo systemctl restart docker && sudo iptables -S DOCKER-USER | grep PANEL-ACL   # правило вернулось
```

Проверка — с двух сторон: с доверенного адреса панель открывается, с любого другого сервера
`timeout 5 bash -c '</dev/tcp/<SERVER_IP>/<PANEL_PORT>'` не проходит (и по IPv6, если он есть),
а VPN-порты проходят. Счётчики: `sudo iptables -L PANEL-ACL -v -n`, `sudo ip6tables -L PANEL-ACL -v -n`.
