<p align="center">
  <img src="assets/icon.png" width="128" height="128" alt="ubuntu-server-admin icon">
</p>

<h1 align="center">ubuntu-server-admin</h1>

<p align="center">
  An agent skill that takes an Ubuntu server from a fresh VPS to production.<br>
  SSH hardening with lockout protection, restore-tested backups, alerts, Docker, LTS upgrades and an optional VPN.<br>
  For Claude Code, Codex, Gemini CLI, Antigravity and other agents that read skills.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Ubuntu%20LTS-24.04%2B-E95420?logo=ubuntu&logoColor=white" alt="Ubuntu LTS 24.04 or later">
  <img src="https://img.shields.io/badge/agent%20skill-Claude%20Code%20%7C%20Codex%20%7C%20Gemini%20CLI%20%7C%20Antigravity-6b5bd6" alt="Agent skill for Claude Code, Codex, Gemini CLI and Antigravity">
  <a href="https://github.com/igor-batrakov/ubuntu-server-admin/commits/master"><img src="https://img.shields.io/github/last-commit/igor-batrakov/ubuntu-server-admin?color=blue" alt="Last commit"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT license"></a>
</p>

<p align="center">
  <b>English</b> · <a href="README.ru.md">Русский</a>
</p>

<p align="center">
  <img src="assets/demo-en.gif" width="720" alt="Illustrated run: diagnostics with verdicts, the lockout checks with a rollback timer, level 1, level 2 with a tested restore, level 3 with a VPN">
</p>

<p align="center"><sub>An illustration of a typical run, not a screen recording.</sub></p>

Most server checklists fail in the same few places: a firewall rule that cuts off your own SSH session,
backups nobody has ever restored, a Docker port that is open to the internet while `ufw status` says
otherwise. This skill gives your coding agent the steps, the checks and the safety rules to set up a server
without those failures, and to audit one that is already running.

You don't need to be an administrator: the agent leads you step by step and checks each result before
moving on. The server needs Ubuntu LTS 24.04 or later; your local machine can run Linux, macOS or Windows.

```sh
git clone https://github.com/igor-batrakov/ubuntu-server-admin.git ~/.claude/skills/ubuntu-server-admin
```

Then ask the agent something like "set up my new VPS", "why is this Docker port open with UFW on" or
"I'm locked out of my server". Paths for other agents are in [Install](#install).

## What you get

The work is split into three levels, and each one ends with a check. Level 3 starts once the basics are in
place.

| Level | Result | Time |
|-------|--------|------|
| **1. Safe to leave running** | SSH by key only, no root or password login, UFW, unattended security updates, fail2ban | about an hour |
| **2. Production** | Offsite backups with a tested restore and a failure alert, Telegram alerts, Docker and nginx with HTTPS if you need them, a server notes file, a test reboot | half a day, then a week of monitoring |
| **3. On demand** | Docker port restrictions (DOCKER-USER), SSH port change, fail2ban recidive, LTS upgrade, image auto-updates with rollback, deep audit, VPN servers with their panels behind nginx | per task |

After level 2 the server looks after itself. It installs security updates, backs itself up, and messages
you in Telegram when the disk or memory runs low, a service fails, a reboot is due or a backup fails.

## How it keeps you safe

**Lockout checks.** Before any step that can cut off access (sshd config, SSH port, `ufw enable`, the
fail2ban whitelist, a release upgrade), the agent makes sure that the provider's web console is open with
root logged in, a second SSH session is alive, key login works from a new session and the configs are backed
up outside `/etc`. Changes to SSH and UFW also get a rollback timer, armed before the change: if a new
session can't log in, the server rolls the config back automatically after five minutes. A release upgrade
can only be rolled back from a provider snapshot or a backup, so the agent makes one first. If you do get
locked out, [`lockout.md`](references/lockout.md) is the runbook for getting back in.

**Diagnostics with verdicts.** [`scripts/diagnose.sh`](scripts/diagnose.sh) only reads. It marks every check
`[OK]`, `[!!]` or `[..]` and ends with a plan by level, each item linked to its file in `references/`: what
to fix before you leave the server running, what to add before you call it production, and what is wrong
with the VPN and published ports. Backups and monitoring set up in some other way are marked as a custom
setup, not flagged as broken.

**Rules for the agent.** They cover the usual ways automation goes wrong. Commands go to the server as script
files, not as nested quoting. Results are checked by their content, not by the exit code. Passwords never pass
through the chat: you type them in your own terminal. Software versions are looked up in the releases, not
taken from the text.

## Quick start: check an existing server

```sh
git clone https://github.com/igor-batrakov/ubuntu-server-admin.git
scp ubuntu-server-admin/scripts/diagnose.sh user@your-server:/tmp/
ssh -t user@your-server 'sudo bash /tmp/diagnose.sh; rm -f /tmp/diagnose.sh'
```

Replace `user@your-server` with your login and the server's address. The script reads `sshd -T`, UFW,
sudoers, timers, Docker and its published ports, fail2ban, certificates, backups, alerts, and the VPN stack
if there is one. It catches problems that can go unnoticed for years:

- databases and admin panels in Docker, reachable from the internet past UFW;
- an SSH port change that never reached `ssh.socket`;
- an AmneziaWG kernel module that isn't built for the kernel the next reboot will load;
- VPN panel SQLite databases backed up as live files instead of consistent dumps;
- a wg-easy container that quietly fell back from AmneziaWG to plain WireGuard.

## Set up a new server

This is a guided scenario in a separate clone of the repository. You don't need to install the skill for it;
if the skill is already installed, you can also just ask the agent in a chat.

```sh
git clone https://github.com/igor-batrakov/ubuntu-server-admin.git && cd ubuntu-server-admin
cp scenario/SETUP_INFO.example.md SETUP_INFO.md   # fill in: IP, SSH key, components, ports
# start your agent in this folder and paste scenario/KICKSTART.md as the first message
```

The template installs both VPN servers by default. For a server without a VPN, set `INSTALL_AWG=no` and
`INSTALL_XRAY=no` in `SETUP_INFO.md`. [`AGENTS.md`](AGENTS.md) tells the agent how to run the scenario
(Claude Code reads it through `CLAUDE.md`). `SETUP_INFO.md` is in `.gitignore`, so real addresses stay out of
git. It holds no passwords: you type the hosting and sudo passwords yourself in a separate terminal window
(the agent's shell has no TTY), and the rest are generated for you.

You will need:

- the server IP and the provider's login, with a web console (VNC or serial) in the provider's panel;
- a password manager;
- static IP addresses, if admin panels should be reachable only from them;
- a domain, only for trusted HTTPS on sites and panels or for a VPN through a CDN.

1 GB of RAM and 10 GB of disk is enough.

## Install

```sh
# Claude Code
git clone https://github.com/igor-batrakov/ubuntu-server-admin.git ~/.claude/skills/ubuntu-server-admin

# Codex, Gemini CLI and other agents that read ~/.agents/skills
git clone https://github.com/igor-batrakov/ubuntu-server-admin.git ~/.agents/skills/ubuntu-server-admin

# Antigravity (CLI, app and IDE)
git clone https://github.com/igor-batrakov/ubuntu-server-admin.git ~/.gemini/config/skills/ubuntu-server-admin
```

Restart the agent session. The skill activates automatically when a request is about a server; to be sure,
name it: "use ubuntu-server-admin to check my server". To update, run `git pull` in that folder.

## What's inside

[`SKILL.md`](SKILL.md) holds the rules, the lockout checks, diagnostics and a "task → file" map. The steps
live in [`references/`](references):

| Topic | File |
|-------|------|
| First login, keys, sudo user, SSH hardening, port change under `ssh.socket` | [`ssh.md`](references/ssh.md) |
| Unattended updates, Ubuntu Pro, time, swap, ports the provider blocks, cleaning up the provider's OS image | [`base-system.md`](references/base-system.md), [`small-vps.md`](references/small-vps.md) |
| fail2ban with escalating bans and recidive | [`fail2ban.md`](references/fail2ban.md) |
| UFW, VPN and panel ports, NAT, Docker bypassing UFW, DOCKER-USER | [`firewall.md`](references/firewall.md) |
| Docker, nginx + HTTPS, reverse proxy for panels | [`docker-nginx.md`](references/docker-nginx.md) |
| Telegram alerts; restic backups with restore and VPN data | [`alerts.md`](references/alerts.md), [`backups.md`](references/backups.md) |
| Final checklist and test reboot; server notes; "I'm locked out" | [`checklist.md`](references/checklist.md), [`passport.md`](references/passport.md), [`lockout.md`](references/lockout.md) |
| Docker image auto-updates with rollback | [`image-updates.md`](references/image-updates.md) |
| Upgrade from one LTS to the next | [`release-upgrade.md`](references/release-upgrade.md) |
| Audit: Lynis, ssh-audit, Trivy | [`audit.md`](references/audit.md) |
| AmneziaWG with wg-easy (with or without the kernel module), protocol versions 1.0–3.1 | [`wg-easy.md`](references/wg-easy.md) |
| AmneziaWG on `amneziawg-go` without a panel; "the client won't connect" | [`amneziawg-userspace.md`](references/amneziawg-userspace.md) |
| Xray through 3x-ui: VLESS + Reality, XHTTP, TLS through a CDN | [`xray.md`](references/xray.md) |
| VPN on Keenetic routers | [`keenetic.md`](references/keenetic.md) |
| End-to-end VPN tests with clients in Docker | [`vpn-testing.md`](references/vpn-testing.md) |

Scripts in [`scripts/`](scripts):

| Script | What it does |
|--------|--------------|
| `diagnose.sh` | Read-only diagnostics for all levels, with verdicts and a plan |
| `ssh-restore.sh` | Restores the whole sshd config from a backup; the rollback timer calls it |
| `sudo-temp-on.sh` | Temporary passwordless sudo that switches itself off on a timer, so the agent can work on its own |
| `set-passwords.sh` | Runs on your computer: generates the root and sudo passwords and sets them over SSH, outside the chat |
| `restic-env.sh`, `tg-setup.sh` | Store the restic and Telegram bot secrets on the server, also outside the chat |

## Tested on

Ubuntu 26.04 servers with 1 vCPU and 1 GB of RAM. Levels 1–2 ran on several servers. In September 2026 a VPN
was set up from scratch by the skill: AmneziaWG through wg-easy and Xray through 3x-ui (RAW and XHTTP with
Reality), checked by clients end to end and again after a reboot. In December 2026 the SSH rollback order and
wg-easy without the kernel module were checked again. Dates and component versions of each run are in
[`CHANGELOG.md`](CHANGELOG.md).

## Component versions

VPN servers and audit tools (AmneziaWG, wg-easy, Xray, 3x-ui, Lynis, Trivy) release often, so the skill never
claims a "current version". The agent looks up the latest releases before installing or updating (section
"Версии" (Versions) in `SKILL.md`), and the text keeps only compatibility thresholds and known breakages. If
something is out of date, please
[open an issue](https://github.com/igor-batrakov/ubuntu-server-admin/issues/new/choose) with the version and
the command output.

## FAQ

**The skill is written in Russian. Will it work for me?** Yes. The agent reads the instructions in Russian
and usually answers in the language you write in; you can also ask it to reply in English. Commands, configs
and file names are the same in any language.

**Can I use it without an agent?** Yes. `SKILL.md` and `references/` are plain Markdown with commands, and
each section starts with an "already done if…" check.

**I used `new-vps-setup`.** Since version 2.0 [new-vps-setup](https://github.com/igor-batrakov/new-vps-setup)
is part of this skill; its history before the merge stays in its own repository. Delete the old skill's
folder so the agent doesn't have to choose between the two.

**Which hosting providers work?** Any VPS with Ubuntu LTS 24.04 or later and a web console. Without a console
the lockout checks have no fallback, so the agent stops before touching SSH.

## Contributing

The most useful reports come from real servers: what didn't work, on which Ubuntu and component version,
with the command output. Issues and pull requests are welcome in English or Russian. If you edit the skill,
read the section "Если ты правишь сам скилл" (editing the skill) in [`AGENTS.md`](AGENTS.md) first.

## License

[MIT](LICENSE) © 2026 Igor Batrakov
