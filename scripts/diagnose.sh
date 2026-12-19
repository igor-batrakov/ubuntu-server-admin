#!/bin/bash
# diagnose.sh — read-only диагностика Ubuntu-сервера с вердиктами: база (уровни 1–2) и VPN (уровень 3).
# Ничего не меняет: только читает конфиги и статусы. Запуск: sudo bash diagnose.sh
# Вывод: [OK] сделано, [!!] надо делать (-> файл из references/ скилла), [..] справочно.
# Сервер, настроенный не по этому скиллу, получает [..] «своя схема», а не ложные [!!].
set -u

if [ "$(id -u)" -ne 0 ]; then
  echo "Нужны права root (sshd -T, ufw, iptables, docker, sudoers). Запусти: sudo bash $0"
  exit 1
fi

TODO=()
ok()   { printf '  [OK] %s\n' "$1"; }
# bad <что> <куда смотреть> <уровень 1|2|3>
bad()  { printf '  [!!] %s  -> %s\n' "$1" "$2"; TODO+=("${3:-1}|$2|$1"); }
info() { printf '  [..] %s\n' "$1"; }
h()    { printf '\n=== %s ===\n' "$*"; }
have() { command -v "$1" >/dev/null 2>&1; }
ind()  { sed 's/^/       /'; }

# Уровень обфускации AmneziaWG по выводу awg show: 1.0 (только jc/s1/s2/статичные h) ловится DPI
awg_level() {
  local o="$1" lvl="1.0"
  echo "$o" | grep -qE '^[[:space:]]*i1:' && lvl="1.5"
  echo "$o" | grep -qE '^[[:space:]]*s3:' && echo "$o" | grep -qE '^[[:space:]]*h1: [0-9]+-[0-9]+' && lvl="2.0"
  [ "$lvl" = 2.0 ] && echo "$o" | grep -qE '^[[:space:]]*i1:' && lvl="2.0 + I1"
  # tools 3.x печатают «random trailers: off» и «disable cookies: off» всегда — 3.x только при включённых ключах
  echo "$o" | grep -qiE '^[[:space:]]*(header protection|random trailers: on|disable cookies: on)' && lvl="3.x"
  echo "$lvl"
}

UFW_ACTIVE=0
UFW_RULES=""
if have ufw && ufw status 2>/dev/null | grep -q '^Status: active'; then
  UFW_ACTIVE=1
  UFW_RULES=$(ufw status 2>/dev/null)
fi
# Разрешён ли порт/протокол в UFW для всех (строка "PORT[/proto] ALLOW Anywhere")
ufw_allows() {
  echo "$UFW_RULES" | grep -E "^$1(/$2)?[[:space:]]+ALLOW[[:space:]]+(IN[[:space:]]+)?Anywhere" >/dev/null
}

# ---------------------------------------------------------------- система
h "Система"
info "$(lsb_release -ds 2>/dev/null || head -1 /etc/os-release), ядро $(uname -r), $(uptime -p 2>/dev/null)"
info "CPU: $(nproc), RAM: $(free -h | awk '/Mem/{print $2}'), диск /: $(df -h / | awk 'END{print $4 " свободно из " $2}'), виртуализация: $(systemd-detect-virt 2>/dev/null)"
if [ -f /var/run/reboot-required ]; then
  bad "ждёт перезагрузки (обновлено ядро или библиотеки)" "base-system.md" 1
else
  ok "перезагрузка не требуется"
fi

# ---------------------------------------------------------------- пользователи
h "Пользователи и sudo"
info "скрипт запустил: ${SUDO_USER:-root}"
SUDOERS=$(getent group sudo | cut -d: -f4)
if [ -n "$SUDOERS" ]; then ok "в группе sudo: $SUDOERS"; else bad "нет ни одного sudo-пользователя, работа только под root (если это осознанная схема — зафиксируй в паспорте)" "ssh.md" 1; fi
NP=$(grep -rn NOPASSWD /etc/sudoers /etc/sudoers.d/ 2>/dev/null | grep -vE ':[[:space:]]*#')
if [ -n "$NP" ]; then
  NPFILE=$(echo "$NP" | head -1 | cut -d: -f1)
  NPUSER=$(echo "$NP" | head -1 | cut -d: -f3- | awk '{print $1}')
  if echo "$NPFILE" | grep -q '90-setup-temp'; then
    EXP=$(systemctl list-timers 'sudo-temp-expire*' --no-legend --no-pager 2>/dev/null | awk '{print $1, $2, $3}' | head -1)
    if [ -n "$EXP" ]; then
      info "режим B: временный NOPASSWD активен до $EXP — снять до финального чеклиста (SKILL.md, «Режимы sudo»)"
    else
      bad "временный NOPASSWD режима B остался ($NPFILE), а таймер снятия НЕ ВИСИТ (перезагрузка?) — снять руками" "SKILL.md, «Режимы sudo»" 1
    fi
  elif echo "$NPFILE" | grep -q cloud-init || echo "$NPUSER" | grep -qE '^(ubuntu|debian|admin|root)$'; then
    bad "дефолтный пользователь хостера с sudo без пароля: $NPUSER ($NPFILE)" "ssh.md" 1
  else
    bad "sudo без пароля у $NPUSER ($NPFILE). Если это осознанное решение — зафиксируй в паспорте; скилл рекомендует sudo с паролем" "ssh.md" 1
  fi
else
  ok "NOPASSWD в sudoers нет"
fi
info "пароль root: $(passwd -S root 2>/dev/null | awk '{print $2}')  (L = заблокирован, P = задан, NP = нет)"
for f in /root/.ssh/authorized_keys /home/*/.ssh/authorized_keys; do
  [ -f "$f" ] && info "$f: $(grep -c . "$f") ключ(ей)"
done

# ---------------------------------------------------------------- ssh
h "SSH (эффективные значения, sshd -T)"
# -C нужен: при любом Match в конфиге sshd -T без него завершается с ошибкой и пустым выводом.
# Это значения для одного контекста (root с localhost) — блоки Match для других смотри руками.
SSHT=$(sshd -T -C user=root,host=localhost,addr=127.0.0.1,lport=22 2>/dev/null)
if [ -z "$SSHT" ]; then
  bad "sshd -T не сработал — конфиг сломан? (sshd -t; journalctl -u ssh)" "lockout.md" 1
else
  val() { echo "$SSHT" | awk -v k="$1" '$1==k{print $2}'; }
  PORTS=$(val port | sort -u)
  info "порт(ы) по конфигу: $(echo "$PORTS" | paste -sd ' ')"
  for p in $PORTS; do
    # слушать должен sshd или systemd (ssh.socket), а не что попало
    if ss -Htlnp "sport = :$p" 2>/dev/null | grep -qE '"(sshd|systemd)"'; then
      ok "порт $p слушает sshd/ssh.socket"
    else
      bad "Port $p задан в конфиге, но его не слушает sshd — под ssh.socket нужен daemon-reload + restart ssh.socket" "ssh.md, «Смена порта»" 1
    fi
    if [ "$UFW_ACTIVE" = 1 ]; then
      if ufw_allows "$p" tcp || { [ "$p" = 22 ] && ufw_allows OpenSSH ""; }; then
        ok "порт SSH $p разрешён в UFW для всех"
      elif echo "$UFW_RULES" | grep -qE "^$p(/tcp)?[[:space:]]+ALLOW"; then
        info "порт SSH $p открыт в UFW только для части адресов — убедись, что это не только VPN-подсеть (иначе падение VPN запрёт вход)"
      else
        bad "порт SSH $p не разрешён в UFW" "firewall.md" 1
      fi
    fi
  done
  PRL=$(val permitrootlogin)
  case "$PRL" in
    no) ok "PermitRootLogin no" ;;
    prohibit-password) bad "PermitRootLogin prohibit-password — root входит по ключу (если это осознанная схема — зафиксируй в паспорте)" "ssh.md" 1 ;;
    *) bad "PermitRootLogin $PRL — root входит по паролю" "ssh.md" 1 ;;
  esac
  if [ "$(val passwordauthentication)" = "no" ]; then ok "PasswordAuthentication no"; else bad "PasswordAuthentication $(val passwordauthentication) — вход по паролю открыт" "ssh.md" 1; fi
  KBD=$(val kbdinteractiveauthentication)
  if [ "$KBD" = no ]; then ok "KbdInteractiveAuthentication no"; else bad "KbdInteractiveAuthentication ${KBD:-?} — второй путь входа по паролю (PAM)" "ssh.md" 1; fi
  AU=$(echo "$SSHT" | awk '$1=="allowusers"{print $2}' | paste -sd ' ')
  if [ -n "$AU" ]; then ok "AllowUsers: $AU"; else bad "AllowUsers не задан" "ssh.md" 1; fi
fi
info "активация: ssh.socket=$(systemctl is-active ssh.socket 2>/dev/null) ssh.service=$(systemctl is-active ssh.service 2>/dev/null)"
info "sshd_config.d: $(ls /etc/ssh/sshd_config.d/ 2>/dev/null | paste -sd ' ')"
for f in /etc/ssh/sshd_config.d/*; do
  [ -e "$f" ] || continue
  case "$f" in
    *.bak*.conf|*.orig*.conf|*.old*.conf)
      bad "$(basename "$f") в sshd_config.d — это бэкап, но оканчивается на .conf и читается как конфиг" "SKILL.md, «Золотые правила»" 1 ;;
    *.conf) ;;
    *) info "$(basename "$f") в sshd_config.d — sshd его не читает (не *.conf), но бэкапам место в /root/config-bak" ;;
  esac
done
# Чужие drop-in с опасными значениями: если эффективное значение другое, защита держится только на порядке имён файлов
LOOSE=$(grep -HsiE '^\s*(PasswordAuthentication|PermitRootLogin)\s+yes' /etc/ssh/sshd_config.d/*.conf 2>/dev/null | sed 's|/etc/ssh/sshd_config.d/||')
if [ -n "$LOOSE" ]; then
  if echo "$SSHT" | grep -qE '^(passwordauthentication|permitrootlogin) yes'; then
    bad "drop-in с yes действует: $(echo "$LOOSE" | paste -sd ';')" "ssh.md" 1
  else
    info "drop-in с yes перебит порядком файлов (first match wins), держится на именах: $(echo "$LOOSE" | paste -sd ';')"
  fi
fi

# ---------------------------------------------------------------- таймеры отката
h "Таймеры отката"
# без --all: только ожидающие срабатывания; отработавшие транзитные таймеры не в счёт
RB=$(systemctl list-timers --no-legend --no-pager 2>/dev/null | grep -E 'ssh-rollback|ufw-rollback')
if [ -n "$RB" ]; then
  while IFS= read -r t; do
    tn=$(echo "$t" | awk '{for(i=1;i<=NF;i++) if($i ~ /\.timer$/) print $i}')
    bad "взведён таймер отката $tn — если проверка закончена, останови его, иначе он откатит изменения" "SKILL.md, «Гейт»" 1
  done <<< "$RB"
else
  ok "висящих таймеров отката нет"
fi

# ---------------------------------------------------------------- ufw
h "Файрвол"
if have ufw; then
  UFWS=$(ufw status verbose 2>/dev/null)
  if [ "$UFW_ACTIVE" = 1 ]; then ok "UFW активен"; else bad "UFW не активен" "firewall.md" 1; fi
  if echo "$UFWS" | grep -q 'Default: deny (incoming)'; then ok "по умолчанию входящие закрыты"; else bad "входящие по умолчанию НЕ закрыты" "firewall.md" 1; fi
  RULES=$(echo "$UFWS" | grep -E 'ALLOW|DENY|REJECT|LIMIT' | grep -v '(v6)')
  F2B=$(echo "$RULES" | grep -c 'by Fail2Ban')
  RULES=$(echo "$RULES" | grep -v 'by Fail2Ban')
  info "правил: $(echo "$RULES" | grep -c .) (IPv6-дубли скрыты; банов fail2ban через ufw: $F2B)"
  echo "$RULES" | ind
else
  bad "ufw не установлен" "firewall.md" 1
fi
info "net.ipv4.ip_forward = $(sysctl -n net.ipv4.ip_forward 2>/dev/null) (Docker включает сам; для VPN на хосте — firewall.md, «NAT и forwarding»)"

# ---------------------------------------------------------------- порты
h "Открытые порты (слушают не на loopback)"
PUB=$(ss -tulnpH 2>/dev/null | awk '$5 !~ /^(127\.|\[::1\])/ {print $1, $5, $7}' | sed 's/users:(("//; s/",.*//' | sort -u)
if [ -n "$PUB" ]; then echo "$PUB" | ind; else info "вне loopback ничего не слушает"; fi
for port in 5432 3306 6379 27017 9200; do
  if echo "$PUB" | grep -qE ' (0\.0\.0\.0|\[::\]|\*):'"$port "; then bad "порт БД $port слушает на всех интерфейсах (должен быть на 127.0.0.1)" "docker-nginx.md" 2; fi
done

# ---------------------------------------------------------------- обновления
h "Автообновления"
# Три условия сразу: пакет реально установлен (образы хостеров бывают с "deinstall ok config-files"
# при лежащем конфиге), оба таймера apt включены, конфиг говорит "1"
UU_PKG=$(dpkg-query -W -f='${Status}' unattended-upgrades 2>/dev/null)
UU_T1=$(systemctl is-enabled apt-daily.timer 2>/dev/null)
UU_T2=$(systemctl is-enabled apt-daily-upgrade.timer 2>/dev/null)
if [ "$UU_PKG" = "install ok installed" ] && [ "$UU_T1" = enabled ] && [ "$UU_T2" = enabled ] \
   && grep -qs 'Unattended-Upgrade "1"' /etc/apt/apt.conf.d/20auto-upgrades; then
  ok "unattended-upgrades установлен, таймеры apt-daily* enabled, конфиг \"1\""
else
  bad "автообновления не работают: пакет «${UU_PKG:-нет}», apt-daily.timer «${UU_T1:-нет}», apt-daily-upgrade.timer «${UU_T2:-нет}»" "base-system.md" 1
fi
AR=$(grep -E '^Unattended-Upgrade::Automatic-Reboot ' /etc/apt/apt.conf.d/50unattended-upgrades 2>/dev/null | grep -o '"[a-z]*"')
info "автоперезагрузка: ${AR:-не задана (по умолчанию false)}"
info "доступно обновлений (локальный кэш apt): $(apt list --upgradable 2>/dev/null | grep -c upgradable)"

# ---------------------------------------------------------------- время
h "Время"
TD=$(timedatectl 2>/dev/null)
info "зона: $(echo "$TD" | awk -F': ' '/Time zone/{print $2}')"
if echo "$TD" | grep -qi 'synchronized: yes'; then ok "часы синхронизированы"; else bad "часы НЕ синхронизированы" "base-system.md" 1; fi

# ---------------------------------------------------------------- fail2ban
h "fail2ban"
if have fail2ban-client; then
  if fail2ban-client status sshd >/dev/null 2>&1; then
    ok "jail sshd работает: $(fail2ban-client status sshd 2>/dev/null | grep -E 'Currently banned' | sed 's/^ *[|`]*- *//')"
  else
    bad "fail2ban установлен, но jail sshd не работает — проверь backend = systemd (journalctl -u fail2ban)" "fail2ban.md" 1
  fi
  LOCALS=$(ls /etc/fail2ban/jail.d/*.local /etc/fail2ban/jail.local 2>/dev/null | sed 's|.*/||' | paste -sd ' ')
  info "свои конфиги: ${LOCALS:-нет}"
  if [ -f /etc/fail2ban/jail.d/sshd.local ] && [ -f /etc/fail2ban/jail.d/local.local ]; then
    bad "в jail.d и sshd.local, и local.local — sshd.local читается позже и перебивает [sshd]; перенести значения в local.local" "fail2ban.md, «Переход со старой схемы»" 1
  fi
  if fail2ban-client status recidive >/dev/null 2>&1; then
    info "recidive: $(fail2ban-client status recidive 2>/dev/null | grep -E 'Total banned' | sed 's/^ *[|`]*- *//') (ноль через неделю работы — recidive фиктивный)"
  fi
else
  bad "fail2ban не установлен" "fail2ban.md" 1
fi

# ---------------------------------------------------------------- диск / журнал / swap
h "Диск, журнал, swap"
df -h -x tmpfs -x devtmpfs -x squashfs -x overlay 2>/dev/null | ind
DUSE=$(df / | awk 'END{print $5+0}')
if [ "$DUSE" -gt 85 ]; then bad "диск / занят на ${DUSE}%" "small-vps.md" 2; fi
info "journald: $(journalctl --disk-usage 2>/dev/null | sed 's/Archived and active journals take up //')"
if grep -rqs '^SystemMaxUse' /etc/systemd/journald.conf /etc/systemd/journald.conf.d/; then ok "лимит журнала задан"; else bad "SystemMaxUse не задан — журнал не ограничен" "base-system.md" 1; fi
DISK_GB=$(df -BG / | awk 'END{print $2+0}')
if [ "$DISK_GB" -le 20 ] && [ "$(systemd-detect-virt 2>/dev/null)" != none ] && dpkg-query -W -f='${Status}' linux-generic 2>/dev/null | grep -q 'ok installed'; then
  info "виртуалка с диском ${DISK_GB} ГБ на linux-generic: прошивки и лишние пакеты занимают ~1.5 ГБ — small-vps.md"
fi
RAM_MB=$(free -m | awk '/Mem/{print $2}')
if [ -n "$(swapon --show --noheadings 2>/dev/null)" ]; then
  ok "swap: $(swapon --show --noheadings 2>/dev/null | awk '{print $1, $3}' | head -1)"
  SWAP_MB=$(free -m | awk '/Swap/{print $2}')
  [ "$SWAP_MB" -gt $((DISK_GB * 1024 / 10 + 64)) ] && info "swap ${SWAP_MB} МБ больше 10% диска — можно уменьшить (base-system.md)"
elif [ "$RAM_MB" -lt 2048 ]; then
  bad "swap нет при RAM ${RAM_MB} МБ — OOM убьёт сервисы" "base-system.md" 1
else
  info "swap нет, RAM ${RAM_MB} МБ — допустимо"
fi
info "/tmp: $(findmnt -no FSTYPE /tmp 2>/dev/null || echo 'на корневом диске')"

# ---------------------------------------------------------------- docker
h "Docker"
DUALL=""; DU4=""; DU6=""
if have docker && docker info >/dev/null 2>&1; then
  info "Docker $(docker version --format '{{.Server.Version}}' 2>/dev/null), firewall backend: $(docker info 2>/dev/null | awk -F': ' '/Firewall Backend/{print $2}'), контейнеров запущено: $(docker ps -q | wc -l)"
  if grep -qs '"max-size"' /etc/docker/daemon.json; then ok "лог-ротация в daemon.json задана"; else bad "daemon.json без max-size — логи контейнеров съедят диск" "docker-nginx.md" 2; fi
  NOLOG=$(docker ps -q | xargs -r docker inspect --format '{{.Name}} {{index .HostConfig.LogConfig.Config "max-size"}}' 2>/dev/null | awk 'NF==1{print $1}' | tr -d / | paste -sd ' ')
  [ -n "$NOLOG" ] && grep -qs '"max-size"' /etc/docker/daemon.json && bad "контейнеры созданы до лог-ротации и её не получили: $NOLOG — пересоздать" "docker-nginx.md" 2
  NR=$(docker ps -q 2>/dev/null | xargs -r docker inspect --format '{{.Name}} {{.HostConfig.RestartPolicy.Name}}' 2>/dev/null | grep -vE ' (unless-stopped|always)$')
  [ -n "$NR" ] && bad "контейнеры без restart-политики (не поднимутся после reboot): $(echo "$NR" | awk '{print $1}' | tr -d / | tr '\n' ' ')" "docker-nginx.md" 2
  RESTARTING=$(docker ps --filter status=restarting --format '{{.Names}}' | paste -sd ' ')
  [ -n "$RESTARTING" ] && bad "контейнеры в Restarting-цикле: $RESTARTING (заброшенный образ после обновления Docker? см. watchtower)" "image-updates.md" 2
  # DOCKER-USER плюс собственные цепочки, в которые он переходит (например PANEL-ACL), для IPv4 и IPv6
  for ipt in iptables ip6tables; do
    have $ipt || continue
    D=$($ipt -S DOCKER-USER 2>/dev/null)
    for ch in $(echo "$D" | awk '/ -j /{print $NF}' | grep -vxE 'ACCEPT|RETURN|DROP|REJECT|LOG' | sort -u); do
      D="$D
$($ipt -S "$ch" 2>/dev/null)"
    done
    DUALL="$DUALL
$D"
    if [ $ipt = iptables ]; then DU4=$D; else DU6=$D; fi
  done
  # Ловушка: REJECT/DROP по --ctorigdstport без --ctdir ORIGINAL совпадает и с ответами контейнера
  if echo "$DUALL" | grep -E -- '--ctorigdstport' | grep -E -- '-j (REJECT|DROP)' | grep -qv -- '--ctdir ORIGINAL' \
     && ! echo "$DUALL" | grep -qE -- '-s 172\.(1[6-9]|2[0-9]|3[01])\.[0-9.]+/[0-9]+ .*-j (ACCEPT|RETURN)'; then
    bad "в DOCKER-USER есть REJECT/DROP по --ctorigdstport без --ctdir ORIGINAL — ответы контейнеров тоже режутся" "firewall.md, «DOCKER-USER»" 3
  fi
else
  info "Docker не установлен или не запущен"
fi
# Закрыт ли опубликованный порт правилами DOCKER-USER своего семейства адресов:
# du_blocks <4|6> <порт> [proto]. Нужен REJECT/DROP по этому порту и протоколу, одного RETURN мало
du_blocks() {
  local rules; if [ "$1" = 6 ]; then rules=$DU6; else rules=$DU4; fi
  echo "$rules" | grep -E -- "--(dport|ctorigdstport) $2( |$)" | grep -E -- "-p ${3:-tcp}( |$)" | grep -qE -- '-j (REJECT|DROP)'
}
# Опубликованные не на loopback адреса порта контейнера, по которым DOCKER-USER доступ не режет
panel_open() {  # panel_open <контейнер> <порт контейнера>
  docker port "$1" "$2/tcp" 2>/dev/null | grep -vE '^(127\.|\[::1\])' | while read -r a; do
    case "$a" in \[*|::*) f=6 ;; *) f=4 ;; esac
    du_blocks "$f" "${a##*:}" tcp || echo "$a"
  done | paste -sd ' '
}

# Порты панелей: 51821 (wg-easy), XUI_PORT или 2053 (3x-ui) — у каждого контейнера свой
PANEL_PORTS=' 51821 2053 '
if have docker; then
  for n in $(docker ps --format '{{.Names}}|{{.Image}}' 2>/dev/null | grep -i '3x-ui' | cut -d'|' -f1); do
    XP=$(docker inspect "$n" --format '{{range .Config.Env}}{{println .}}{{end}}' 2>/dev/null | awk -F= '$1=="XUI_PORT"{print $2}')
    [ -n "$XP" ] && PANEL_PORTS="$PANEL_PORTS$XP "
  done
  PUBD=$(docker ps --format '{{.Names}}|{{.Ports}}' 2>/dev/null | while IFS='|' read -r n ports; do
          echo "$ports" | tr ',' '\n' | grep -oE '(0\.0\.0\.0|\[::\]|::):[0-9]+(-[0-9]+)?->[0-9]+/(tcp|udp)' \
            | sed -E 's/^0\.0\.0\.0:/4|/; s/^(\[::\]|::):/6|/' | awk -v n="$n" -F'->' '{split($1,b,"|"); split($2,a,"/"); print n"|"b[1]"|"b[2]"|"a[1]"|"a[2]}'
        done | sort -u)
  if [ -n "$PUBD" ]; then
    h "Порты контейнеров, опубликованные на все адреса (Docker обходит UFW)"
    SENSITIVE="$PANEL_PORTS 5432 3306 6379 27017 9000 9090 3000 8080 "
    while IFS='|' read -r n fam p cp proto; do
      if du_blocks "$fam" "$p" "$proto"; then
        info "$n: $p/$proto (IPv$fam) — доступ ограничен правилами DOCKER-USER (проверь с чужого адреса, vpn-testing.md)"
      elif [[ "$SENSITIVE" == *" $p "* || "$SENSITIVE" == *" $cp "* ]]; then
        bad "$n: $p/$proto (IPv$fam, панель/БД) доступен из интернета В ОБХОД UFW — опубликовать на 127.0.0.1 (за nginx) или закрыть DOCKER-USER" "firewall.md, «Админ-панели VPN»" 3
      elif ufw_allows "$p" "$proto"; then
        ok "$n: $p/$proto (IPv$fam) открыт всем и разрешён в UFW (осознанно)"
      else
        info "$n: $p/$proto (IPv$fam) открыт всем через Docker — для VPN-порта это нормально; если это не VPN, закрой"
      fi
    done <<< "$PUBD"
  fi
fi

# ---------------------------------------------------------------- amneziawg: хост
h "AmneziaWG: модуль и userspace"
if lsmod | grep -q '^amneziawg'; then
  ok "kernel-модуль загружен, версия протокола $(modinfo -F version amneziawg 2>/dev/null)"
elif modinfo amneziawg >/dev/null 2>&1; then
  info "kernel-модуль установлен ($(modinfo -F version amneziawg)), но не загружен"
else
  info "kernel-модуля amneziawg нет (wg-easy с OVERRIDE_AUTO_AWG=awg работает и без него — userspace)"
fi
if have dkms && dkms status 2>/dev/null | grep -qi amneziawg; then
  DK=$(dkms status 2>/dev/null | grep -i amneziawg)
  if echo "$DK" | grep -q "$(uname -r).*installed"; then
    ok "DKMS: модуль собран под текущее ядро $(uname -r)"
  else
    bad "DKMS: модуля нет под текущее ядро $(uname -r) — после обновления ядра не пересобрался (заголовки?)" "wg-easy.md, «Установка kernel-модуля»" 3
  fi
  # Ядро следующей загрузки — самое новое в /boot: модуль должен быть собран и под него
  NEXTK=$(ls -1v /boot/vmlinuz-* 2>/dev/null | tail -1 | sed 's|/boot/vmlinuz-||')
  if [ -n "$NEXTK" ] && [ "$NEXTK" != "$(uname -r)" ]; then
    if echo "$DK" | grep -q "$NEXTK.*installed"; then
      ok "DKMS: модуль собран и под ядро следующей загрузки $NEXTK"
    else
      bad "DKMS: под ядро следующей загрузки $NEXTK модуля нет — после перезагрузки AmneziaWG пропадёт" "wg-easy.md, «Установка kernel-модуля»" 3
    fi
  fi
  HDR=$(dpkg-query -W -f='${Status}' linux-headers-generic linux-headers-virtual linux-headers-kvm 2>/dev/null | grep -c 'install ok installed')
  [ "$HDR" -eq 0 ] && bad "нет метапакета заголовков (linux-headers-generic и т.п.): после обновления ядра DKMS не соберёт модуль" "wg-easy.md, «Установка kernel-модуля»" 3
fi
if pgrep -x amneziawg-go >/dev/null; then
  info "работает userspace amneziawg-go (на хосте или в контейнере)"
fi
if have awg; then
  AWGOUT=$(awg show all 2>&1)
  if echo "$AWGOUT" | grep -q 'invalid length'; then
    bad "awg show: «invalid length» — tools и модуль AmneziaWG разных поколений" "wg-easy.md, «Версии протокола»" 3
  fi
  for i in $(awg show interfaces 2>/dev/null); do
    D=$(awg show "$i" 2>/dev/null)
    PORT=$(echo "$D" | awk '/listening port:/{print $3}')
    PEERS=$(echo "$D" | grep -c '^peer:')
    if echo "$D" | grep -qE '^[[:space:]]*jc:'; then
      LVL=$(awg_level "$D")
      ok "$i: порт $PORT, пиров $PEERS, уровень обфускации $LVL"
      [ "$LVL" = "1.0" ] && bad "$i: обфускация AWG 1.0 — ловится DPI, поднять до 1.5+ (I1)" "wg-easy.md, «Поднять обфускацию»" 3
    else
      bad "$i: нет jc/jmin — это обычный WireGuard без обфускации" "amneziawg-userspace.md" 3
    fi
    if [ -n "$PORT" ] && [ "$UFW_ACTIVE" = 1 ] && ! ufw_allows "$PORT" udp; then
      bad "$i: UDP $PORT не разрешён в UFW" "firewall.md" 3
    fi
  done
fi

# ---------------------------------------------------------------- wg-easy
h "wg-easy"
WGE=$(docker ps --format '{{.Names}}|{{.Image}}' 2>/dev/null | grep -i 'wg-easy' | head -1)
if [ -n "$WGE" ]; then
  N=${WGE%%|*}; IMG=${WGE#*|}
  VER=$(docker inspect "$N" --format '{{index .Config.Labels "org.opencontainers.image.version"}}' 2>/dev/null)
  info "контейнер $N, образ $IMG${VER:+, версия $VER}, tools: $(docker exec "$N" awg --version 2>/dev/null | awk '{print $2}')"
  # Только имена переменных: значения (пароли) не выводим и не храним
  ENVN=$(docker inspect "$N" --format '{{range .Config.Env}}{{println .}}{{end}}' 2>/dev/null | cut -d= -f1)
  ENVV() { docker inspect "$N" --format '{{range .Config.Env}}{{println .}}{{end}}' 2>/dev/null | awk -F= -v k="$1" '$1==k{print $2}'; }
  if echo "$ENVN" | grep -qxE 'PASSWORD_HASH|WG_HOST'; then
    bad "это wg-easy v14 (PASSWORD_HASH/WG_HOST): образ v15 с этими переменными не стартует — обновление только миграцией, не pull" "wg-easy.md" 3
    UIPORT=$(ENVV PORT)
  else
    UIPORT=51821
  fi
  echo "$ENVN" | grep -qx 'INIT_PASSWORD' && bad "INIT_PASSWORD всё ещё в окружении контейнера — после первого старта убрать из compose" "wg-easy.md" 3
  if docker exec "$N" sh -c 'ps | grep -q "[a]mneziawg-go"' 2>/dev/null; then
    info "режим: userspace amneziawg-go в контейнере"
  elif lsmod | grep -q '^amneziawg'; then
    info "режим: kernel-модуль"
  fi
  WSHOW=$(docker exec "$N" awg show 2>/dev/null || docker exec "$N" wg show 2>/dev/null)
  if echo "$ENVN" | grep -qx 'EXPERIMENTAL_AWG'; then
    if echo "$WSHOW" | grep -qE '^[[:space:]]*jc:'; then
      LVL=$(awg_level "$WSHOW")
      ok "AmneziaWG активен, уровень обфускации: $LVL"
      [ "$LVL" = "1.0" ] && bad "обфускация AWG 1.0 (дефолт wg-easy: без I1, S3/S4, диапазонов H) — ловится DPI; поднять и задать I1 клиентам" "wg-easy.md, «Поднять обфускацию»" 3
    elif [ -n "$WSHOW" ]; then
      bad "EXPERIMENTAL_AWG задан, но в awg show нет jc — wg-easy откатился на обычный WireGuard (нет модуля и нет OVERRIDE_AUTO_AWG=awg?)" "wg-easy.md" 3
    else
      bad "awg/wg show внутри $N ничего не вернул — интерфейс не поднят?" "vpn-testing.md, «Если не работает»" 3
    fi
    echo "$ENVN" | grep -qx 'OVERRIDE_AUTO_AWG' || info "OVERRIDE_AUTO_AWG не задан: без модуля wg-easy молча станет обычным WireGuard"
  else
    info "EXPERIMENTAL_AWG не включён — это обычный WireGuard без обфускации"
  fi
  UIALL=$(docker port "$N" "${UIPORT:-51821}/tcp" 2>/dev/null | grep -vE '^(127\.|\[::1\])' | paste -sd ' ')
  UIOPEN=$(panel_open "$N" "${UIPORT:-51821}")
  if [ -z "$UIALL" ]; then
    ok "панель wg-easy только на loopback"
  elif [ -n "$UIOPEN" ]; then
    bad "веб-панель wg-easy опубликована на $UIOPEN без ограничения — должна быть на 127.0.0.1 за nginx" "docker-nginx.md, «Reverse proxy для панелей»" 3
  else
    info "веб-панель wg-easy на $UIALL, доступ ограничен DOCKER-USER (основной путь — 127.0.0.1 за nginx)"
  fi
else
  info "wg-easy не запущен"
fi

# ---------------------------------------------------------------- xray / 3x-ui
h "xray / 3x-ui"
FOUND=0
while IFS='|' read -r n img; do
  [ -n "$n" ] || continue
  FOUND=1
  info "контейнер $n, образ $img"
  if echo "$img" | grep -qi '3x-ui'; then
    info "$n: $(docker exec "$n" sh -c '/app/bin/xray-linux-* version' 2>/dev/null | head -1 | awk '{print $1, $2}')"
    XP=$(docker inspect "$n" --format '{{range .Config.Env}}{{println .}}{{end}}' 2>/dev/null | awk -F= '$1=="XUI_PORT"{print $2}')
    XP=${XP:-2053}
    [ "$XP" = 2053 ] && bad "$n: панель на дефолтном порту 2053 (XUI_PORT не задан; в образе ещё и admin/admin по умолчанию)" "xray.md, «Безопасность панели»" 3
    PPALL=$(docker port "$n" "$XP/tcp" 2>/dev/null | grep -vE '^(127\.|\[::1\])' | paste -sd ' ')
    PPOPEN=$(panel_open "$n" "$XP")
    if [ -z "$PPALL" ]; then
      ok "$n: панель ($XP) только на loopback"
    elif [ -n "$PPOPEN" ]; then
      bad "$n: панель опубликована на $PPOPEN без ограничения — должна быть на 127.0.0.1 за nginx" "xray.md, «Установка»" 3
    else
      info "$n: панель на $PPALL, доступ ограничен DOCKER-USER"
    fi
  else
    MNT=$(docker inspect "$n" --format '{{range .Mounts}}{{println .Destination}}{{end}}' 2>/dev/null)
    CMD=$(docker inspect "$n" --format '{{join .Config.Cmd " "}}' 2>/dev/null)
    if echo "$MNT" | grep -qx '/etc/xray' && ! echo "$MNT" | grep -q '^/usr/local/etc/xray' && ! echo "$CMD" | grep -q '/etc/xray'; then
      bad "$n: конфиг смонтирован в /etc/xray, а образ читает /usr/local/etc/xray — xray работает без твоего конфига" "xray.md, «Установка xray в Docker»" 3
    fi
  fi
  WARN=$(docker logs --tail 500 "$n" 2>&1 | grep -iE 'deprecated|minimal client|warning.*(reality|serverName|target|port)' \
         | sed -E 's/^[0-9/]+ [0-9:.]+ //' | sort -u | head -4)
  [ -n "$WARN" ] && echo "$WARN" | while IFS= read -r w; do info "лог $n: ${w:0:160}"; done
done < <(docker ps --format '{{.Names}}|{{.Image}}' 2>/dev/null | grep -iE '3x-ui|xray')
[ "$FOUND" = 0 ] && info "xray / 3x-ui не запущены"

# ---------------------------------------------------------------- бэкапы и алерты
h "Бэкапы и алерты"
# Схема скилла: restic + backup-daily.timer + backup-failed.service + HC_PING_URL + tg-alert + healthcheck cron.
# Другая схема: любые таймеры/крон с backup|dump|health|heartbeat|notify|alert в имени → [..], не [!!].
# Системные dpkg-db-backup.timer, cron.daily/dpkg и logrotate есть на любом Ubuntu — это не бэкап, исключаем.
TIMERS=$(systemctl list-timers --all --no-legend --no-pager 2>/dev/null | awk '{print $(NF-1)}' \
  | grep -iE 'backup|dump|restic|borg|snapshot|health|heartbeat|notify|alert|resource|check|monitor' \
  | grep -vE '^(dpkg-db-backup|logrotate|man-db|e2scrub|fstrim|apt-daily|snapd|ua-|ubuntu-advantage|motd)' | sort -u | paste -sd ' ')
CRONS=$(grep -rlisE 'backup|dump|restic|borg|rclone|health|notify|alert' /etc/cron.d /etc/cron.daily /etc/cron.hourly /etc/cron.weekly /var/spool/cron/crontabs 2>/dev/null \
  | grep -vE '/(dpkg|logrotate|man-db|apt-compat|e2scrub_all|sysstat)$' | paste -sd ' ')
TOOLS=$(for t in restic borg rclone duplicity; do have $t && printf '%s ' "$t"; done)
NOTIFIERS=$(find /usr/local/bin /usr/local/sbin -maxdepth 1 -type f -perm -u+x -iregex '.*\(alert\|notify\|tg-\|telegram\|ntfy\).*' \
  -not -name '*.bak*' -not -name '*~' -not -name '*.orig' -not -name '*.old' -printf '%f ' 2>/dev/null)
# Push-мониторинг (heartbeat в Gatus/healthchecks/ntfy вместо локального отправителя): ищем по содержимому
PUSH_ALL=$(grep -rlisE 'gatus|heartbeat|healthchecks|hc-ping|api\.telegram\.org|ntfy\.sh|pushover' \
  --exclude='*.bak*' --exclude='*~' --exclude='*.orig' --exclude='*.old' \
  /usr/local/bin /usr/local/sbin /etc/systemd/system /etc/restic /root/.config/restic 2>/dev/null | sed 's|.*/||' | sort -u)
PUSH_N=$(echo "$PUSH_ALL" | grep -c .)
PUSH=$(echo "$PUSH_ALL" | head -10 | paste -sd ' ')
[ "$PUSH_N" -gt 10 ] && PUSH="$PUSH … и ещё $((PUSH_N - 10))"
# Данные, которые легко забыть в бэкапе: каталоги compose-проектов, тома и bind-mount контейнеров
# (кроме системных ro-путей вроде /lib/modules), сертификаты acme.sh
DDATA=$( { have docker && docker ps -aq 2>/dev/null | xargs -r docker inspect -f \
    '{{index .Config.Labels "com.docker.compose.project.working_dir"}} {{range .Mounts}}{{if .RW}}{{.Source}} {{end}}{{end}}' 2>/dev/null
  [ -d /root/.acme.sh ] && echo /root/.acme.sh; } | tr ' ' '\n' | grep '^/' \
  | grep -vE '^/(lib|usr|proc|sys|dev|run|var/run|boot)(/|$)|^/etc/(localtime|timezone)$' | sort -u \
  | awk '{a[NR]=$0} END{for(i=1;i<=NR;i++){d=0; for(j=1;j<=NR;j++) if(i!=j && index(a[i], a[j] "/")==1) d=1; if(!d) print a[i]}}')
# Скрипт бэкапа — из юнита (у скилла /usr/local/bin/backup-now, у других схем путь свой);
# дампы баз ищем в нём и в соседних backup-* (pre-скрипты)
BN=$(systemctl show backup-daily.service -p ExecStart --value 2>/dev/null | grep -o 'path=[^ ;]*' | head -1 | cut -d= -f2)
BN=${BN:-/usr/local/bin/backup-now}
BFILES=$(ls "$BN" /usr/local/bin/backup-* /usr/local/sbin/backup-* 2>/dev/null | sort -u)

if have restic && systemctl is-enabled backup-daily.timer >/dev/null 2>&1; then
  # enabled ≠ работает: остановленный таймер тоже enabled, но следующего запуска у него нет
  NEXT=$(systemctl list-timers backup-daily.timer --no-legend --no-pager 2>/dev/null | awk '$1!="-" && $1!="n/a"{print $1, $2, $3}')
  if systemctl is-active backup-daily.timer >/dev/null 2>&1 && [ -n "$NEXT" ]; then
    ok "схема скилла: restic + backup-daily.timer (следующий $NEXT)"
  else
    bad "backup-daily.timer включён, но не активен или без следующего запуска — бэкапы не идут (systemctl start backup-daily.timer)" "backups.md" 2
  fi
  LAST=$(systemctl show backup-daily.service -p ExecMainStartTimestamp --value 2>/dev/null)
  RES=$(systemctl show backup-daily.service -p Result --value 2>/dev/null)
  info "последний запуск: ${LAST:-не было}, результат: ${RES:-?} (свежесть снапшота: restic snapshots --latest 1)"
  [ "$RES" = success ] || [ -z "$LAST" ] || bad "последний бэкап завершился с ошибкой ($RES): journalctl -u backup-daily.service" "backups.md" 2
  if systemctl cat backup-failed.service >/dev/null 2>&1; then ok "backup-failed.service есть"; else bad "нет алерта о падении бэкапа (backup-failed.service)" "backups.md" 2; fi
  # Непустое значение с https://, а не наличие строки: шаблон env кладёт HC_PING_URL='' и у пропустивших
  HC=$(grep -s '^export HC_PING_URL=' /root/.config/restic/env | cut -d= -f2- | tr -d "'\"" )
  if printf '%s' "$HC" | grep -q '^https://'; then ok "healthchecks.io ping задан"; else info "dead-man's switch (healthchecks.io) не настроен — пропуск бэкапа заметишь только по тишине (backups.md, раздел 3)"; fi
  # Таймер есть — ещё не значит, что бэкапится нужное: сверяем данные с массивом PATHS в backup-now
  BPATHS=$(awk '/^PATHS=\(/{f=1; sub(/^PATHS=\(/, "")} f{sub(/#.*/, ""); if (sub(/\).*/, "")) f=0; print}' "$BN" 2>/dev/null | tr -s ' \t' '\n' | grep '^/')
  MISS=""
  for s in $DDATA; do
    hit=""
    for p in $BPATHS; do case "$s" in "$p"|"${p%/}"/*) hit=1; break ;; esac; done
    [ -z "$hit" ] && MISS="$MISS $s"
  done
  if [ -z "$BPATHS" ]; then
    [ -n "$DDATA" ] && info "состав бэкапа не сверить автоматически (нет PATHS=( в $BN) — проверь руками, что бэкапятся: $(echo "$DDATA" | paste -sd ' ')"
  elif [ -n "$MISS" ]; then bad "данные мимо бэкапа (нет в PATHS $BN):$MISS" "backups.md" 2
  elif [ -n "$DDATA" ]; then ok "данные контейнеров и сертификаты под PATHS $BN"; fi
  # SQLite в томах VPN-контейнеров — дампом через .backup, по каждой базе отдельно
  for n in $(docker ps --format '{{.Names}}|{{.Image}}' 2>/dev/null | grep -iE 'wg-easy|3x-ui' | cut -d'|' -f1); do
    for src in $(docker inspect "$n" --format '{{range .Mounts}}{{if .RW}}{{.Source}} {{end}}{{end}}' 2>/dev/null); do
      while IFS= read -r db; do
        [ -n "$db" ] || continue
        b=$(basename "$db")
        # без закомментированных строк: в шаблоне backup-now пример дампа лежит комментарием
        # shellcheck disable=SC2086  # BFILES — список путей без пробелов
        if grep -hE '(\.backup|^[[:space:]]*dump[[:space:]])' $BFILES 2>/dev/null | grep -vE '^[[:space:]]*#' | grep -qF "$b"; then
          # имя дампа — как у базы или с датой (x-ui-2026-12-19.db)
          DF=$(find /var/backups -maxdepth 3 -type f \( -name "$b" -o -name "${b%.db}-[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9].db" \) -mmin -2880 2>/dev/null | head -1)
          if [ -n "$DF" ]; then ok "$n: $b дампится через sqlite3 .backup, свежий дамп $DF"
          else bad "$n: дамп $b настроен, но свежего (за 2 суток) в /var/backups нет — дамп не выполняется?" "backups.md, раздел 10" 3; fi
        else
          bad "$n: $db бэкапится живым файлом, без sqlite3 .backup (WAL — копия бывает пустой)" "backups.md, раздел 10" 3
        fi
      done < <(find "$src" -maxdepth 2 -name '*.db' 2>/dev/null)
    done
  done
elif [ -n "$TIMERS$CRONS$TOOLS" ]; then
  info "своя схема бэкапов — таймеры: ${TIMERS:-нет}; cron: ${CRONS:-нет}; инструменты: ${TOOLS:-нет}"
  info "сверь с принципами backups.md: offsite, проверенное восстановление, алерт при падении, dead-man's switch"
  [ -n "$DDATA" ] && info "проверь, что схема бэкапит данные контейнеров и сертификаты: $(echo "$DDATA" | paste -sd ' ')"
else
  bad "бэкапов не видно: нет restic/borg/rclone и ни одного таймера или cron с backup в имени" "backups.md" 2
fi

if [ -x /usr/local/bin/tg-alert ] && [ -s /root/.config/tg-alert/env ]; then
  ok "tg-alert настроен (/root/.config/tg-alert/env)"
elif [ -x /usr/local/bin/tg-alert ]; then
  bad "tg-alert есть, но /root/.config/tg-alert/env пуст — токен не настроен (scripts/tg-setup.sh)" "alerts.md" 2
elif [ -n "$NOTIFIERS" ]; then
  info "свой канал алертов: ${NOTIFIERS% } — проверь, что тестовое сообщение доходит"
elif [ -n "$PUSH" ]; then
  info "push-мониторинг (heartbeat/telegram в скриптах и юнитах): $PUSH — проверь, что пропуск heartbeat даёт алерт"
else
  bad "нет канала алертов (tg-alert или аналог)" "alerts.md" 2
fi
if [ -f /etc/cron.d/healthcheck ]; then
  ok "healthcheck.sh в cron есть"
  if have docker && ! grep -qs 'docker ps' /usr/local/bin/healthcheck.sh; then
    bad "healthcheck.sh не смотрит контейнеры — unhealthy и перезапуск по кругу пройдут молча" "alerts.md" 2
  fi
elif echo "$TIMERS $CRONS" | grep -qiE 'health|resource|monitor'; then
  info "своя проверка ресурсов: $(echo "$TIMERS $CRONS" | tr ' ' '\n' | grep -iE 'health|resource|monitor' | paste -sd ' ')"
else
  bad "нет проверки ресурсов (healthcheck.sh) — диск/память/упавшие сервисы никто не заметит" "alerts.md" 2
fi

# ---------------------------------------------------------------- сервисы / веб
h "Упавшие сервисы"
FAILED=$(systemctl --failed --no-pager --no-legend --plain 2>/dev/null | awk '{print $1}' | tr '\n' ' ')
if [ -n "$FAILED" ]; then bad "упавшие юниты: $FAILED (journalctl -u <unit>)" "checklist.md" 2; else ok "упавших сервисов нет"; fi

h "Веб и HTTPS"
if have nginx; then
  info "$(nginx -v 2>&1), sites-enabled: $(ls /etc/nginx/sites-enabled/ 2>/dev/null | tr '\n' ' ')"
  # Сертификаты — из полного конфига nginx -T (раскрывает include и симлинки sites-enabled),
  # независимо от того, кто их выпустил (certbot, acme.sh, вручную)
  NGT=$(nginx -T 2>/dev/null)
  if [ -z "$NGT" ]; then bad "nginx -T не сработал — конфиг с ошибкой? (nginx -t)" "docker-nginx.md" 2; fi
  CERTS=$(echo "$NGT" | grep -E '^\s*ssl_certificate\s' | awk '{print $2}' | tr -d ';' | sort -u)
  if [ -n "$CERTS" ]; then
    NOW=$(date +%s)
    while IFS= read -r c; do
      [ -f "$c" ] || { bad "ssl_certificate $c не найден на диске" "docker-nginx.md" 2; continue; }
      END=$(openssl x509 -in "$c" -noout -enddate 2>/dev/null | cut -d= -f2)
      ENDS=$(date -d "$END" +%s 2>/dev/null || echo 0)
      DAYS=$(( (ENDS - NOW) / 86400 ))
      SELF=""
      [ "$(openssl x509 -in "$c" -noout -issuer 2>/dev/null | sed 's/^issuer=//')" = "$(openssl x509 -in "$c" -noout -subject 2>/dev/null | sed 's/^subject=//')" ] && SELF=" (самоподписанный)"
      if [ -z "$SELF" ] && [ "$DAYS" -lt 14 ]; then bad "сертификат $c истекает через $DAYS дн. — автопродление не работает?" "docker-nginx.md" 2
      else ok "сертификат $(basename "$(dirname "$c")")/$(basename "$c"): ещё $DAYS дн.$SELF"; fi
    done <<< "$CERTS"
    ISS=""
    have certbot && ISS="certbot"
    [ -d /root/.acme.sh ] && ISS="${ISS:+$ISS + }acme.sh"
    case "$ISS" in
      "") info "выпуск: не certbot и не acme.sh — проверь, кто продлевает" ;;
      *+*) info "выпуск: $ISS — два продлевателя; убедись, что они не выпускают одни и те же домены" ;;
      *) info "выпуск: $ISS" ;;
    esac
  else
    info "nginx без ssl_certificate — HTTPS не настроен (если сайт или панели наружу есть — docker-nginx.md)"
  fi
else
  info "nginx не установлен"
fi

# ---------------------------------------------------------------- паспорт
h "Паспорт сервера"
if [ -f /root/server-notes.md ]; then
  ok "/root/server-notes.md есть (обновлён $(date -r /root/server-notes.md +%F)) — прочитай его перед настройкой"
else
  bad "паспорта сервера нет (если карточка сервера ведётся вне сервера — это допустимо, отметь в ней)" "passport.md" 2
fi

# ---------------------------------------------------------------- итог
h "Итог: что делать (файлы — в references/ скилла)"
if [ "${#TODO[@]}" -eq 0 ]; then
  echo "  Всё проверенное в порядке. Осталось пройти чеклист руками (checklist.md)."
else
  for lvl in 1 2 3; do
    L=$(printf '%s\n' "${TODO[@]}" | awk -F'|' -v l="$lvl" '$1==l' | sort -t'|' -k2,2)
    [ -n "$L" ] || continue
    case $lvl in
      1) echo "  Уровень 1 — сервер нельзя оставлять включённым, пока это не закрыто:" ;;
      2) echo "  Уровень 2 — без этого сервер не «прод»:" ;;
      3) echo "  Уровень 3 — VPN и опубликованные порты:" ;;
    esac
    echo "$L" | awk -F'|' '{printf "    %-40s %s\n", $2, $3}'
  done
fi
printf '\nГотово. Скрипт ничего не менял.\n'
