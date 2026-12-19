# SSH: первый вход, пользователь, ключи, hardening, порт

Опасные шаги здесь — правка `sshd_config.d`, смена порта, `AllowUsers` — только через гейт из
SKILL.md. Ввод паролей и passphrase — только в отдельном окне терминала пользователя (правила
для агента в SKILL.md).

## Первый вход по ключу и обновление системы

Хостер обычно отдаёт root с паролем в письме или панели. Этот пароль вводится **один раз** в
приглашении ssh и больше нигде не нужен: ниже он будет заменён. В чат агента, в файл или в
аргумент команды он не попадает никогда.

**На локальной машине, в отдельном окне терминала.** Что нужно знать до запуска:
- `ssh-keygen` спросит passphrase — пароль от самого ключа. Пустой (просто Enter) означает,
  что любой, кто скопирует файл ключа с твоего компьютера, войдёт на сервер. С passphrase
  ключ бесполезен без неё. Ставь passphrase, а чтобы не вводить её при каждом подключении —
  `ssh-add` ниже запоминает её в агенте (на macOS — в связке ключей).
- При вводе паролей и passphrase **символы не отображаются**. Это норма, а не зависание.
- `ssh-copy-id` спросит пароль хостера один раз. Агент его не видит.

```bash
ssh-keygen -t ed25519 -f ~/.ssh/<server>_<device> -C "<server>_<device>"
ssh-add ~/.ssh/<server>_<device>          # macOS: ssh-add --apple-use-keychain ~/.ssh/<server>_<device>
ssh-copy-id -i ~/.ssh/<server>_<device>.pub root@<SERVER_IP>   # пропусти, если хостер уже положил ключ
ssh -o BatchMode=yes -i ~/.ssh/<server>_<device> root@<SERVER_IP> id   # uid=0(root) → дальше всё по ключу
```
Без `ssh-add` последняя проверка (и все проверки агента по ключу) упадёт: `BatchMode` не
умеет спрашивать passphrase. Тип ключа — **ed25519** (не RSA), имя `<server>_<device>` (тип в
имени не нужен — он внутри ключа), один ключ на сервер. На Windows без `ssh-copy-id` — блок
ниже, в «Вход по ключу под своим пользователем», подставив `root@<SERVER_IP>`.

Сразу же alias в `~/.ssh/config` на локальной машине — им пользуются все команды дальше
(пока пользователь не создан, `User root`; после следующего шага поменяй на `<USERNAME>`):
```
Host <alias>
    HostName <SERVER_IP>
    User root
    IdentityFile ~/.ssh/<server>_<device>
    IdentitiesOnly yes
```

Дальше на сервере под root:
```bash
apt update && apt upgrade -y
apt autoremove -y && apt-get clean       # clean: на 10-ГБ диске скачанные .deb занимают до гигабайта
# Если ядро обновилось — потребуется reboot (см. вывод или /var/run/reboot-required).
# Перезагружай осознанно: reboot   # и переподключись через ~30-60с
```

## Отдельный sudo-пользователь и пароли (не работаем под root)

**Уже сделано, если:** `getent group sudo` показывает твоего пользователя,
`sudo grep -r NOPASSWD /etc/sudoers.d/` ничего не находит (кроме `90-setup-temp`, если ты
осознанно в режиме B), и пароль хостера уже заменён.

На сервере под root — пользователь без интерактивного ввода пароля, ключ копируется от root.
Сначала посмотри `cat /root/.ssh/authorized_keys`: там должен быть **только твой** ключ.
Хостеры иногда кладут туда свой управляющий ключ, и он переехал бы к sudo-пользователю.
```bash
adduser --disabled-password --gecos '' <USERNAME>
usermod -aG sudo <USERNAME>
install -d -m 700 -o <USERNAME> -g <USERNAME> /home/<USERNAME>/.ssh
install -m 600 -o <USERNAME> -g <USERNAME> /root/.ssh/authorized_keys /home/<USERNAME>/.ssh/authorized_keys
```
После этого в `~/.ssh/config` на локальной машине смени `User root` на `User <USERNAME>`.

**Пароли — ни в чат, ни в команду, ни на диск сервера.** Новый пароль root (нужен для консоли
провайдера) и пароль sudo-пользователя ставит локальный скрипт `scripts/set-passwords.sh` из
каталога скилла. Запускает его **пользователь в отдельном окне терминала**, не агент:
```bash
bash <каталог скилла>/scripts/set-passwords.sh root@<SERVER_IP> <USERNAME>
```
Что он делает: генерирует оба пароля в файл `~/.vps/<SERVER_IP>.env` **на твоём компьютере**
(права 600), передаёт их на сервер через `chpasswd` по stdin (не через аргументы и не файлом
на сервере), печатает только статус. На уже настроенном сервере, где root по SSH закрыт,
подключайся своим пользователем в режиме B и добавь `--user-only`: пароль root не трогается.
Ожидаемый вывод:
```
создан ~/.vps/<SERVER_IP>.env — сохрани пароли в менеджер паролей, потом удали файл
  root: пароль задан
  <USERNAME>: пароль задан
готово: пароли установлены, в вывод не попали
```
Теперь открой этот файл **в том же отдельном окне терминала, не через агента** (иначе пароли
попадут в его контекст) и сохрани оба в менеджер паролей:
```bash
cat ~/.vps/<SERVER_IP>.env                         # Linux; macOS — можно open -e ~/.vps/<SERVER_IP>.env
notepad $env:USERPROFILE\.vps\<SERVER_IP>.env      # Windows PowerShell
```
Файл **пока не удаляй**: пароль sudo понадобится в гейте (вход в консоль провайдера) и в
режиме A. Удаление — пункт финального чеклиста (`checklist.md`). Пароль хостера с этого момента
недействителен — так и задумано.

> **sudo оставляем с запросом пароля.** NOPASSWD-sudo снимает последний барьер при
> компрометации ключа или сессии. Пароль sudo нужен и как fallback, если потеряется SSH-ключ.
> Root не блокируем, а меняем: его пароль нужен для консоли провайдера (`lockout.md`).

**Дефолтный пользователь хостера.** Если в диагностике `grep NOPASSWD` что-то нашёл (обычно
`/etc/sudoers.d/90-cloud-init-users` для пользователя `ubuntu`), у этого пользователя sudo
без пароля и, как правило, **пароля нет вообще**. Два варианта:

- **Заводишь нового пользователя** (рекомендуется) — после того, как проверил вход и sudo
  под новым (гейт, п. 3), дефолтного запри: `sudo passwd -l ubuntu` (блокирует пароль;
  `AllowUsers` в hardening закроет ему и SSH). Файл `90-cloud-init-users` можно удалить.
- **Оставляешь дефолтного** — сначала задай ему пароль (`sudo passwd ubuntu`), **проверь `sudo`
  в новой сессии**, и только потом убирай файл с NOPASSWD. Иначе останешься без sudo вообще.

## Вход по ключу под своим пользователем

**Уже сделано, если:** проверка из гейта (п. 3) проходит — `ssh -o BatchMode=yes …` под
твоим пользователем печатает `uid=…`.

Ключ уже создан и скопирован пользователю. Если ключа у пользователя ещё нет (сервер достался
настроенным), добавь его с локальной машины:
```bash
ssh-copy-id -i ~/.ssh/<server>_<device>.pub <USERNAME>@<SERVER_IP>   # спросит пароль пользователя
```

> **На Windows 10/11** OpenSSH-клиент встроен (`ssh`, `ssh-keygen` работают так же), но
> **`ssh-copy-id` там нет.** Два пути:
> - **Проще всего — WSL:** установи Ubuntu через WSL и выполняй команды как для Linux.
> - **Чистый PowerShell** — сгенерируй ключ и скопируй его на сервер вручную:
>   ```powershell
>   ssh-keygen -t ed25519 -f $env:USERPROFILE\.ssh\<server>_<device> -C "<server>_<device>"
>   Get-Content $env:USERPROFILE\.ssh\<server>_<device>.pub | ssh <USERNAME>@<SERVER_IP> "mkdir -p ~/.ssh && chmod 700 ~/.ssh && cat >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys"
>   ```
>   Файл конфига — `%USERPROFILE%\.ssh\config` (тот же формат, что выше).

**Проверь вход по ключу в ОТДЕЛЬНОЙ сессии (старую не закрывай!):**
```bash
ssh -t -i ~/.ssh/<server>_<device> -o IdentitiesOnly=yes <USERNAME>@<SERVER_IP> 'whoami; sudo whoami'
```
Ожидаемый вывод: первая строка `<USERNAME>`, затем запрос пароля sudo, затем `root`.
`-t` обязателен: без терминала `sudo` не сможет спросить пароль и упадёт с «a terminal is required».
Проверка агентом — неинтерактивно: `ssh -o BatchMode=yes <alias> id` → `uid=1000(<USERNAME>)`.

## SSH hardening ⚠️ гейт обязателен

**Уже сделано, если:** `sudo sshd -T | grep -iE '^(permitrootlogin|passwordauthentication|kbdinteractiveauthentication) '`
показывает все три строки со значением `no`.

**Пройди гейт** (все пункты), потом создай `/etc/ssh/sshd_config.d/00-hardening.conf`.
Имя начинается с `00-` намеренно: в `sshd_config.d/` действует «first match wins», файлы
читаются по алфавиту, и `50-cloud-init.conf` хостера с `PasswordAuthentication yes` перебил
бы любой `99-…`. С `00-` наш файл первый, и чужой трогать не нужно (откат из гейта удаляет
только его). Проверь, что он первый: `ls /etc/ssh/sshd_config.d/`.
```
PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
MaxAuthTries 3
AllowTcpForwarding local
X11Forwarding no
AllowAgentForwarding no
ClientAliveInterval 300
ClientAliveCountMax 2
AllowUsers <USERNAME>
```

> `AllowTcpForwarding local` разрешает локальный проброс (`ssh -L` — заглянуть в панель или
> сервис на `127.0.0.1`) и запрещает удалённый (`-R`). Если форвардинг не нужен вообще —
> ставь `no`. `KbdInteractiveAuthentication no` закрывает второй путь входа по паролю (через
> PAM), который `PasswordAuthentication no` не трогает.
> `AllowUsers` — перечисли **всех**, кто должен входить (через пробел). Кого нет в списке —
> не войдёт, даже с ключом.

Примени и проверь:
```bash
sudo sshd -t                                              # синтаксис ОК? (пустой вывод = ОК)
sudo systemctl reload ssh                                 # без reload новый файл не действует
sudo sshd -T | grep -iE '^(permitrootlogin|passwordauthentication|kbdinteractiveauthentication) '
```
Ожидаемый вывод — три строки с `no`. При блоках `Match` в конфиге `sshd -T` без контекста
показывает только глобальные значения: проверяй и с параметрами реального входа,
`sudo sshd -T -C user=<USERNAME>,host=<твой хост>,addr=<твой IP>`.

Теперь **новая сессия** → вход по ключу и sudo работают → `sudo systemctl stop ssh-rollback.timer`.

**Новый файл действует только после `reload`/`restart`.** Под `ssh.socket` (24.04/26.04) sshd —
постоянный процесс, а не новый на каждое подключение: проверено на 26.04 — drop-in без `reload`
на следующее подключение не подействовал. Значит, «файл положен» ≠ «файл применён»: таймер
отката взводится до `reload`, а результат проверяется по `sshd -T` и новой сессии.

**cloud-init и порядок файлов.** `/etc/ssh/sshd_config.d/50-cloud-init.conf` с
`PasswordAuthentication yes` есть почти на любом образе хостера. Он не мешает, пока наш файл
называется `00-…`. Если `sshd -T` всё же показывает `yes` — значит, есть файл, который
сортируется раньше твоего (`ls /etc/ssh/sshd_config.d/`): переименуй свой так, чтобы он был
первым. Проверяй эффективные значения через `sudo sshd -T`, а не содержимое файлов.

**Сервер уже настроен по старой схеме** (`99-hardening.conf` плюс правленный
`50-cloud-init.conf`)? Не мигрируй ради красоты: работает — не трогай. Если всё же меняешь,
таймер отката из гейта должен возвращать **прежний состав каталога** из бэкапа, а не удалять
один файл и не копировать поверх — `scripts/ssh-restore.sh` (ниже, «Смена порта», п. 2). Иначе
откат оставит `50-cloud-init.conf` с `yes` без `99-…` (вход по паролю открыт) или новый файл
рядом со старыми.

**Рискованные правки** (ограничение алгоритмов, смена аутентификации): положить файл, сразу
`sudo sshd -t`, при ошибке убрать его — до `reload` он не действует. `sshd -t` ловит синтаксис,
но **не** ловит «ни один клиент не сможет договориться» об алгоритмах — для этого вход новой
сессией после `reload`, а последний рубеж — таймер и консоль провайдера.

## Смена порта SSH под `ssh.socket` ⚠️ гейт обязателен

На 24.04/26.04 sshd запускается через systemd-сокет, но `Port` по-прежнему задаётся в
`sshd_config` (или drop-in в `sshd_config.d/`): генератор `sshd-socket-generator` читает его
оттуда. Просто `restart ssh` порт **не сменит** — нужно пересобрать сокет. Как устроено на
сервере: `systemctl is-active ssh.socket ssh.service` (сокет `inactive` — классический sshd
без сокета, тогда хватает `restart ssh`).

Порядок:
1. Новый порт открыть **заранее** — в UFW и в облачном файрволе хостера, если он есть:
   `sudo ufw allow <PORT>/tcp comment 'SSH new port'`.
2. Таймер отката (гейт) — `scripts/ssh-restore.sh`: возвращает **прежний состав**
   `sshd_config` и `sshd_config.d` (новый drop-in с `Port`, которого нет в бэкапе, исчезает),
   готовит копию рядом и подменяет рабочий каталог, только если копия полная, сломанный состав
   оставляет рядом для разбора, ssh перезапускает, только если `sshd -t` прошёл:
   ```bash
   scp <каталог скилла>/scripts/ssh-restore.sh <alias>:/tmp/
   sudo install -m 700 /tmp/ssh-restore.sh /root/ssh-restore.sh && rm /tmp/ssh-restore.sh
   T=$(date -u -d '+5 min' '+%F %T UTC')
   sudo systemd-run --unit=ssh-rollback --on-calendar="$T" /bin/bash /root/ssh-restore.sh /root/config-bak/ssh.<дата>
   ```
3. `Port <PORT>` в `00-hardening.conf` (или отдельным drop-in), `sudo sshd -t`.
4. Применить и проверить:
   ```bash
   sudo systemctl daemon-reload && sudo systemctl restart ssh.socket
   sudo ss -tlnp | grep -E 'sshd|systemd'      # слушает новый порт?
   ```
5. Вход на новый порт **новой** сессией (по ключу) и `sudo -n true` или `sudo whoami`; только
   потом снять таймер. Старое правило UFW для 22 убрать последним, после записи нового порта
   в `~/.ssh/config` и в fail2ban (`port =` в `fail2ban.md`).

Override сокета с `ListenStream` нужен только на Ubuntu 22.10–23.10; с 24.04 порт берётся из
`sshd_config`.

## Добавить или сменить ключ, не запираясь

Порядок «добавить новый → проверить → удалить старый»:
```bash
# 1. Локально: ed25519 с passphrase
ssh-keygen -t ed25519 -f ~/.ssh/<server>_<device> -C "<server>_<device>"
# 2. Добавить .pub РЯДОМ со старым (append, старый НЕ трогать)
ssh-copy-id -i ~/.ssh/<server>_<device>.pub <user>@<host>
# 3. Загрузить в агент и проверить вход по НОВОМУ ключу в ОТДЕЛЬНОЙ сессии + sudo
ssh-add ~/.ssh/<server>_<device>       # macOS: --apple-use-keychain
ssh -t -i ~/.ssh/<server>_<device> -o IdentitiesOnly=yes <user>@<host> 'whoami; sudo whoami'
# 4. Обновить ~/.ssh/config: IdentityFile ~/.ssh/<server>_<device> + IdentitiesOnly yes
# 5. ТОЛЬКО ТЕПЕРЬ на сервере удалить старый ключ (с бэкапом)
ssh <alias> 'cp ~/.ssh/authorized_keys ~/.ssh/authorized_keys.bak-$(date +%F) && sed -i "/<old-key-comment>/d" ~/.ssh/authorized_keys'
```

**Перед сменой пользователя входа / закрытием root** проверь `sudo passwd -S <user>` = `P`
(пароль есть) — консоль провайдера как fallback на случай потери SSH.

**sudo и редирект:** `sudo cmd < /root/file` падает с `Permission denied` — редирект `<`
открывает shell под обычным пользователем, не под root. Используй `sudo cat /root/file | …` или
`sudo sh -c '… < /root/file'`.
