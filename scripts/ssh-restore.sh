#!/bin/bash
# ssh-restore.sh <бэкап> — откат конфигурации sshd к бэкапу из гейта (/root/config-bak/ssh.<дата>):
# прежние sshd_config и sshd_config.d целиком (новые drop-in исчезают), затем пересборка сокета.
# Для таймера отката, когда меняли больше одного файла или порт:
#   sudo install -m 700 ssh-restore.sh /root/ssh-restore.sh
#   sudo systemd-run --unit=ssh-rollback --on-calendar="$T" /bin/bash /root/ssh-restore.sh /root/config-bak/ssh.<дата>
# Копия готовится рядом и проверяется; рабочий каталог подменяется только целиком, сломанный
# состав сохраняется рядом (sshd_config.d.failed-*) для разбора. Перезапуск — только если sshd -t ок.
set -u
B="${1:?каталог бэкапа, например /root/config-bak/ssh.2026-12-19-1800}"
E=/etc/ssh
log() { echo "ssh-restore: $*"; logger -t ssh-restore "$*" 2>/dev/null || true; }

[ -d "$B/sshd_config.d" ] && [ -f "$B/sshd_config" ] || { log "нет бэкапа в $B — ничего не тронуто"; exit 1; }
N=$(mktemp -d "$E/.restore.XXXX") || { log "не создать временный каталог"; exit 1; }
trap 'rm -rf "$N"' EXIT
if ! cp -a "$B/sshd_config" "$B/sshd_config.d" "$N/"; then
  log "копия бэкапа не удалась (диск?) — рабочая конфигурация не тронута"; exit 1
fi
# Копия полная: столько же файлов и байт, сколько в бэкапе
cnt() { find "$1" -type f | wc -l; }
sz()  { du -sb "$1" | cut -f1; }
if [ "$(cnt "$N/sshd_config.d")" != "$(cnt "$B/sshd_config.d")" ] || [ "$(sz "$N/sshd_config.d")" != "$(sz "$B/sshd_config.d")" ]; then
  log "копия бэкапа неполная — рабочая конфигурация не тронута"; exit 1
fi

F="$E/sshd_config.d.failed-$(date +%F-%H%M%S)-$$"
mv "$E/sshd_config.d" "$F" || { log "не переименовать рабочий sshd_config.d"; exit 1; }
if ! mv "$N/sshd_config.d" "$E/sshd_config.d"; then
  mv "$F" "$E/sshd_config.d"; log "подмена не удалась — вернул рабочий каталог"; exit 1
fi
cp -a "$E/sshd_config" "$F.sshd_config" 2>/dev/null || true
mv "$N/sshd_config" "$E/sshd_config"

# Перезапускать то, чем sshd запускается на этом сервере: сокет — если он включён (в т.ч.
# enabled-runtime) или сейчас активен (запущен вручную, слушает новый порт); иначе классический
# sshd. Включённый, но упавший во время правки сокет тоже перезапускается.
UNITS=ssh.service
case "$(systemctl is-enabled ssh.socket 2>/dev/null)" in enabled|enabled-runtime) UNITS="ssh.socket ssh.service" ;; esac
systemctl is-active -q ssh.socket 2>/dev/null && UNITS="ssh.socket ssh.service"
if sshd -t; then
  # shellcheck disable=SC2086  # UNITS — список юнитов
  if systemctl daemon-reload && systemctl restart $UNITS; then
    log "конфигурация из $B восстановлена, сокет пересобран; сломанная — $F"
  else
    log "конфигурация восстановлена, но перезапуск ssh не удался — нужна консоль"; exit 1
  fi
else
  log "после отката sshd -t с ошибкой — ssh НЕ перезапущен, нужна консоль; сломанная — $F"
  exit 1
fi
