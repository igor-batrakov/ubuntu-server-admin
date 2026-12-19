# Docker и nginx: установка, логи, HTTPS, reverse proxy для панелей

## Docker — уровень 2 (если приложения или VPN в контейнерах)

**Уже сделано, если:** `docker --version` работает и `/etc/docker/daemon.json` содержит `max-size`.

### Установка — из репозитория Docker

Официальный apt-репозиторий (обновляется вместе с системой через `apt upgrade`), а не
`curl … | sh`. Скрипт файлом (правила для агента в SKILL.md):
```bash
#!/bin/bash
set -euo pipefail
apt-get install -y ca-certificates curl
install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc
CODENAME=$(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}")
printf 'Types: deb\nURIs: https://download.docker.com/linux/ubuntu\nSuites: %s\nComponents: stable\nSigned-By: /etc/apt/keyrings/docker.asc\n' \
  "$CODENAME" > /etc/apt/sources.list.d/docker.sources
apt-get update
apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
docker version --format '{{.Server.Version}}'
```
Свежий релиз Ubuntu репозиторий Docker поддерживает не с первого дня: `apt-get update` с
`404` на `dists/<codename>` — значит, ещё нет, сверить с https://docs.docker.com/engine/install/ubuntu/.

```bash
sudo usermod -aG docker <USERNAME>      # перелогинься, чтобы группа применилась
```
> Членство в группе `docker` фактически равно root (через `docker run -v /:/host`). Это
> приемлемо для одного администратора, но не давай эту группу пользователям, которым не
> доверяешь полный доступ к серверу. Без группы — `sudo docker …`.

### Лог-ротация (обязательно — иначе логи съедят диск)
`/etc/docker/daemon.json`:
```json
{
  "log-driver": "json-file",
  "log-opts": { "max-size": "10m", "max-file": "3" }
}
```
```bash
sudo systemctl restart docker
```
Настройка действует на **новые** контейнеры. Уже созданные сохраняют прежнюю — пересоздать
(`docker compose up -d --force-recreate` в каталоге проекта) и проверить:
`sudo docker inspect -f '{{.Name}} {{.HostConfig.LogConfig}}' $(sudo docker ps -q)`.

### Контейнеры должны переживать перезагрузку
В `docker-compose.yml` у каждого сервиса `restart: unless-stopped` (или `--restart unless-stopped`
в `docker run`). Без этого после ночной автоперезагрузки (`base-system.md`) приложение не
поднимется — проверяется контрольной перезагрузкой (`checklist.md`).

### Docker обходит UFW
Опубликованный порт открыт всему интернету независимо от UFW — `firewall.md`, «Docker обходит
UFW». Чувствительные порты — только `127.0.0.1:…`.

---

## nginx + HTTPS — уровень 2 (если есть веб-приложение и домен)

**Уже сделано, если:** `curl -sI https://<DOMAIN>` отвечает `HTTP/2 200` (или 301/302) и
`sudo certbot renew --dry-run` проходит.

nginx как reverse proxy перед приложением (приложение слушает `127.0.0.1`, наружу — только nginx).

```bash
sudo apt install nginx -y
```

`/etc/nginx/sites-available/<app>`:
```nginx
server {
    listen 80;
    server_name <DOMAIN>;
    location / {
        proxy_pass http://127.0.0.1:<APP_PORT>;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
}
```
```bash
sudo ln -s /etc/nginx/sites-available/<app> /etc/nginx/sites-enabled/
sudo nginx -t && sudo systemctl reload nginx
```

**HTTPS бесплатно через Let's Encrypt (certbot сам выпустит и настроит автопродление):**
```bash
sudo apt install certbot python3-certbot-nginx -y
sudo certbot --nginx -d <DOMAIN>
# Автопродление уже настроено таймером. Проверка:
sudo certbot renew --dry-run
```

Защита: добавь `server_tokens off;` в `/etc/nginx/nginx.conf` (скрыть версию nginx) и
security-заголовки (`Strict-Transport-Security`, `X-Content-Type-Options nosniff`).

---

## Reverse proxy для панелей VPN (wg-easy, 3x-ui) — уровень 3

Панели слушают только `127.0.0.1` (`wg-easy.md`, `xray.md`), nginx отдаёт их наружу на
отдельном порту с HTTPS, лимитом запросов и UFW по доверенным IP.

**Общее:**
- `limit_req zone=panel` требует объявленной зоны, иначе `nginx -t` падает. Файл
  `/etc/nginx/conf.d/panel-limit.conf`: `limit_req_zone $binary_remote_addr zone=panel:10m rate=10r/s;`
  (контекст `http`, `conf.d` в него входит). Один на все панели.
- Убрать default-сайт (`/etc/nginx/sites-enabled/default`), если он не нужен, иначе nginx
  слушает 80. После удаления `reload` старый сокет 80 может не отпустить — `systemctl restart nginx`.
- Внешний порт панели открыть в UFW **только** доверенным IP (`firewall.md`, «Админ-панели VPN»).
- Порт 443 обычно занят xray (Reality) — панели на других портах.

**Сертификат:**
- **Есть домен** — certbot: `sudo certbot certonly --nginx -d <DOMAIN>` (или `--standalone`, если
  80 свободен), пути `/etc/letsencrypt/live/<DOMAIN>/fullchain.pem` и `privkey.pem`.
- **Нет домена** — браузер не будет доверять никакому сертификату на голый IP «из коробки».
  Варианты по убыванию: (1) не открывать панель наружу вовсе — `ssh -L <port>:127.0.0.1:<port>
  <alias>` и `http://127.0.0.1:<port>` локально; (2) самоподписанный сертификат с IP в SAN,
  отпечаток которого пользователь сверяет один раз при первом входе (`openssl x509 -noout
  -fingerprint -sha256 -in …`), не «нажимая дальше» вслепую:
  ```bash
  sudo openssl req -x509 -nodes -days 825 -newkey rsa:2048 \
    -keyout /etc/ssl/private/panel.key -out /etc/ssl/certs/panel.crt \
    -subj "/CN=<SERVER_IP>" -addext "subjectAltName=IP:<SERVER_IP>"
  ```

`/etc/nginx/sites-available/<panel>` (по файлу на панель):
```nginx
server {
    listen <EXTERNAL_UI_PORT> ssl;
    server_name <DOMAIN или SERVER_IP>;

    ssl_certificate     <fullchain.pem или /etc/ssl/certs/panel.crt>;
    ssl_certificate_key <privkey.pem или /etc/ssl/private/panel.key>;

    add_header Strict-Transport-Security "max-age=63072000" always;   # только с доменом
    add_header X-Frame-Options DENY always;
    add_header X-Content-Type-Options nosniff always;

    limit_req zone=panel burst=20 nodelay;

    location / {
        # wg-easy: 127.0.0.1:51821; 3x-ui: 127.0.0.1:<PANEL_PORT> (панель на своём base path)
        proxy_pass http://127.0.0.1:<PANEL_LOCAL_PORT>;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
    }
}
```
```bash
sudo ln -s /etc/nginx/sites-available/<panel> /etc/nginx/sites-enabled/
sudo nginx -t && sudo systemctl reload nginx
curl -sk -o /dev/null -w '%{http_code}\n' https://127.0.0.1:<EXTERNAL_UI_PORT>/   # 200/302, не 502
```
`502` — панель не слушает `127.0.0.1:<PANEL_LOCAL_PORT>` (`sudo docker port <контейнер>`).

**Панель недоступна через VPN этого же сервера.** Когда клиент (роутер, ноутбук) гонит весь
трафик (`0.0.0.0/0`) в туннель, WireGuard добавляет маршрут к IP сервера в обход туннеля.
Запрос к панели идёт напрямую через провайдера клиента, с его адреса, не из списка
доверенных — UFW режет. Решение: из туннеля обращаться к панели по адресу сервера, который
виден только изнутри туннеля, и разрешить в UFW источник, с которого такой запрос приходит
(`firewall.md`, «Админ-панели VPN»):
- **VPN на хосте** (`amneziawg-go`): адрес сервера в VPN-подсети (`10.x.x.1`), источник —
  `<VPN_SUBNET>`.
- **wg-easy в Docker:** `10.8.0.1` — адрес внутри контейнера, nginx хоста там нет. До хоста —
  шлюз docker-сети wg-easy (`10.42.42.1` в примере compose), источник — адрес контейнера
  (`10.42.42.42`, wg-easy маскирует клиентов). Эта схема здесь не проверялась: проверить
  `curl` из туннеля и счётчиком правила (`sudo ufw status verbose`, `iptables -L -v`).

Сертификат будет на другое имя — для этого случая ожидаемо.
