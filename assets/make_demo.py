#!/usr/bin/env python3
"""Генерирует демо-GIF для ubuntu-server-admin: схематичный прогон скилла в терминале.
Не запись реальной сессии. Pillow + Menlo. Строки появляются прогрессивно.

  uv run --with pillow assets/make_demo.py              # assets/demo.gif (русский, README.ru.md)
  uv run --with pillow assets/make_demo.py --en         # assets/demo-en.gif (английский, README.md)
  ... [OUT] [FRAMES_DIR]                                 # свой путь и PNG-превью трёх кадров
"""
from PIL import Image, ImageDraw, ImageFont
import os, sys

ARGS = [a for a in sys.argv[1:] if a != "--en"]
EN = "--en" in sys.argv[1:]
OUT = ARGS[0] if ARGS else ("assets/demo-en.gif" if EN else "assets/demo.gif")
FRAMES_DIR = ARGS[1] if len(ARGS) > 1 else None

W = 1040
FONT = ImageFont.truetype("/System/Library/Fonts/Menlo.ttc", 19)
FONT_B = ImageFont.truetype("/System/Library/Fonts/Menlo.ttc", 19, index=1)  # bold
LH = 29          # высота строки
PAD_X, PAD_TOP = 34, 74
BAR_H = 46

C = dict(
    bg="#0f1117", bar="#181b24", text="#d5d9e2", muted="#6b7280",
    green="#4ade80", red="#f87171", yellow="#fbbf24", blue="#60a5fa",
    cyan="#22d3ee", purple="#c084fc", white="#ffffff",
)

# Каждая строка — список сегментов (текст, цвет[, bold]). None = пустая строка.
# Группы: строки одной группы появляются одним кадром.
def seg(*parts):
    return [(p if isinstance(p, tuple) else (p, "text")) for p in parts]

SCRIPT_RU = [
    # (строки группы, задержка кадра мс)
    ([seg(("> ", "muted"), ("Проверь мой сервер, доведи до прода и подними VPN", "blue"))], 900),
    ([None, seg(("● ", "text"), ("Using skill: ", "text"), ("ubuntu-server-admin", "purple"))], 900),
    ([None, seg(("▶ 0 · Диагностика", "cyan", 1), ("   sudo bash /tmp/diagnose.sh   ", "muted"), ("read-only", "muted"))], 700),
    ([seg(("  [OK] ", "green"), ("Ubuntu 26.04.1 LTS · 2 vCPU · 4 ГБ · перезагрузка не требуется", "text"))], 450),
    ([seg(("  [!!] ", "red"), ("PasswordAuthentication yes · AllowUsers не задан", "text"), ("→ ssh.md", "yellow"))], 450),
    ([seg(("  [!!] ", "red"), ("UFW не активен", "text"), ("→ firewall.md", "yellow"))], 450),
    ([seg(("  [!!] ", "red"), ("бэкапов не видно · нет канала алертов", "text"), ("→ backups.md", "yellow"))], 450),
    ([seg(("  План: ", "muted"), ("уровень 1", "yellow"), (" → ", "muted"), ("уровень 2", "yellow"), (" → ", "muted"), ("уровень 3 (VPN)", "yellow"))], 1200),
    ([None, seg(("▶ Гейт от «я заперся»", "cyan", 1), ("   перед правкой sshd", "muted"))], 700),
    ([seg(("  ✓ ", "green"), ("консоль провайдера открыта", "text"), ("     ✓ ", "green"), ("вторая SSH-сессия жива", "text"))], 450),
    ([seg(("  ✓ ", "green"), ("вход по ключу: uid=1000", "text"), ("        ✓ ", "green"), ("бэкап /etc/ssh", "text"))], 450),
    ([seg(("  ✓ ", "green"), ("таймер отката взведён (5 мин, UTC)", "text"), (" — ДО reload", "yellow"))], 1100),
    ([None, seg(("▶ Уровень 1 · hardening", "cyan", 1))], 600),
    ([seg(("  ✓ ", "green"), ("00-hardening.conf → sshd -t → reload → ", "text"), ("новая сессия входит", "green"))], 450),
    ([seg(("  ✓ ", "green"), ("таймер снят · автообновления · fail2ban · UFW deny incoming", "text"))], 450),
    ([seg(("  Уровень 1 пройден", "green", 1), (" — сервер можно оставить включённым", "text"))], 1100),
    ([None, seg(("▶ Уровень 2 · прод", "cyan", 1), ("   алерты в Telegram · restic → B2 offsite", "muted"))], 600),
    ([seg(("  ✓ ", "green"), ("учебное восстановление: cmp совпал", "text"), ("   ✓ ", "green"), ("алерт о падении пришёл", "text"))], 450),
    ([seg(("  ✓ ", "green"), ("контрольная перезагрузка", "text"), ("   ✓ ", "green"), ("паспорт сервера", "text"))], 900),
    ([None, seg(("▶ Уровень 3 · VPN", "cyan", 1), ("   wg-easy + AmneziaWG · 3x-ui (Reality)", "muted"))], 600),
    ([seg(("  ✓ ", "green"), ("обфускация 1.0 → 2.0 + I1 · панели на 127.0.0.1 за nginx", "text"))], 450),
    ([seg(("  ✓ ", "green"), ("клиент в Docker: IP сервера, 10 МБ через туннель, I1 на проводе", "text"))], 450),
    ([seg(("  ✓ ", "green"), ("дампы SQLite панелей — в ежедневном бэкапе", "text"))], 900),
    ([None, seg(("✓ Готово — сервер в проде.", "green", 1), (" Дальше сервер обслуживает себя сам.", "text"))], 4000),
]

SCRIPT_EN = [
    ([seg(("> ", "muted"), ("Check my server, bring it to production and set up a VPN", "blue"))], 900),
    ([None, seg(("● ", "text"), ("Using skill: ", "text"), ("ubuntu-server-admin", "purple"))], 900),
    ([None, seg(("▶ 0 · Diagnostics", "cyan", 1), ("   sudo bash /tmp/diagnose.sh   ", "muted"), ("read-only", "muted"))], 700),
    ([seg(("  [OK] ", "green"), ("Ubuntu 26.04.1 LTS · 2 vCPU · 4 GB · no reboot required", "text"))], 450),
    ([seg(("  [!!] ", "red"), ("PasswordAuthentication yes · no AllowUsers", "text"), ("→ ssh.md", "yellow"))], 450),
    ([seg(("  [!!] ", "red"), ("UFW is inactive", "text"), ("→ firewall.md", "yellow"))], 450),
    ([seg(("  [!!] ", "red"), ("no backups found · no alert channel", "text"), ("→ backups.md", "yellow"))], 450),
    ([seg(("  Plan: ", "muted"), ("level 1", "yellow"), (" → ", "muted"), ("level 2", "yellow"), (" → ", "muted"), ("level 3 (VPN)", "yellow"))], 1200),
    ([None, seg(("▶ Lockout gate", "cyan", 1), ("   before touching sshd", "muted"))], 700),
    ([seg(("  ✓ ", "green"), ("provider console open", "text"), ("          ✓ ", "green"), ("second SSH session alive", "text"))], 450),
    ([seg(("  ✓ ", "green"), ("key login: uid=1000", "text"), ("            ✓ ", "green"), ("/etc/ssh backed up", "text"))], 450),
    ([seg(("  ✓ ", "green"), ("rollback timer armed (5 min, UTC)", "text"), (" — BEFORE reload", "yellow"))], 1100),
    ([None, seg(("▶ Level 1 · hardening", "cyan", 1))], 600),
    ([seg(("  ✓ ", "green"), ("00-hardening.conf → sshd -t → reload → ", "text"), ("new session logs in", "green"))], 450),
    ([seg(("  ✓ ", "green"), ("timer off · auto-updates · fail2ban · UFW deny incoming", "text"))], 450),
    ([seg(("  Level 1 done", "green", 1), (" — the server is safe to leave running", "text"))], 1100),
    ([None, seg(("▶ Level 2 · production", "cyan", 1), ("   Telegram alerts · restic → B2 offsite", "muted"))], 600),
    ([seg(("  ✓ ", "green"), ("test restore: cmp matches", "text"), ("     ✓ ", "green"), ("failure alert received", "text"))], 450),
    ([seg(("  ✓ ", "green"), ("test reboot", "text"), ("                   ✓ ", "green"), ("server passport", "text"))], 900),
    ([None, seg(("▶ Level 3 · VPN", "cyan", 1), ("   wg-easy + AmneziaWG · 3x-ui (Reality)", "muted"))], 600),
    ([seg(("  ✓ ", "green"), ("protocol 1.0 → 2.0 + I1 · panels on 127.0.0.1 behind nginx", "text"))], 450),
    ([seg(("  ✓ ", "green"), ("client in Docker: server IP, 10 MB through the tunnel, I1 on the wire", "text"))], 450),
    ([seg(("  ✓ ", "green"), ("panel SQLite dumps in the daily backup", "text"))], 900),
    ([None, seg(("✓ Done — the server is in production.", "green", 1), (" The server now looks after itself.", "text"))], 4000),
]

SCRIPT = SCRIPT_EN if EN else SCRIPT_RU

all_lines = [l for group, _ in SCRIPT for l in group]
H = PAD_TOP + LH * len(all_lines) + 40

def draw_frame(lines, cursor=True):
    im = Image.new("RGB", (W, H), C["bg"])
    d = ImageDraw.Draw(im)
    d.rectangle([0, 0, W, BAR_H], fill=C["bar"])
    for i, col in enumerate(("#ff5f57", "#febc2e", "#28c840")):
        d.ellipse([22 + i * 22, 16, 36 + i * 22, 30], fill=col)
    title = "ubuntu-server-admin · demo" if EN else "ubuntu-server-admin · демо"
    tw = d.textlength(title, font=FONT)
    d.text(((W - tw) / 2, 13), title, font=FONT, fill=C["muted"])
    y = PAD_TOP
    for ln in lines:
        if ln is not None:
            x = PAD_X
            for part in ln:
                text, color = part[0], part[1]
                bold = len(part) > 2 and part[2]
                f = FONT_B if bold else FONT
                if text.startswith("→ "):      # ссылка на раздел — фиксированная колонка
                    x = 740
                d.text((x, y), text, font=f, fill=C[color])
                x += d.textlength(text, font=f)
        y += LH
    if cursor:
        d.rectangle([PAD_X, y + 4, PAD_X + 11, y + LH - 6], fill=C["muted"])
    return im

frames, durations = [], []
shown = []
for group, delay in SCRIPT:
    shown = shown + group
    frames.append(draw_frame(shown, cursor=(group is not SCRIPT[-1][0])))
    durations.append(delay)
# мигание курсора на паузе после диагностики и финальный кадр без курсора
frames[-1] = draw_frame(shown, cursor=False)

# квантование в общую палитру, чтобы кадры не мерцали
pal = frames[-1].convert("P", palette=Image.ADAPTIVE, colors=64)
q = [f.quantize(palette=pal, dither=Image.NONE) for f in frames]
os.makedirs(os.path.dirname(OUT) or ".", exist_ok=True)
q[0].save(OUT, save_all=True, append_images=q[1:], duration=durations, loop=0, optimize=True, disposal=1)
print(f"{OUT}: {W}x{H}, {len(q)} кадров, {os.path.getsize(OUT)/1024:.0f} КБ, {sum(durations)/1000:.1f} с")

if FRAMES_DIR:
    os.makedirs(FRAMES_DIR, exist_ok=True)
    for i in (4, 12, len(frames) - 1):
        frames[i].save(f"{FRAMES_DIR}/frame_{i:02d}.png")
    print("превью:", FRAMES_DIR)
