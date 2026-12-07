# CasaOS installer for Debian 13

[![CI](https://github.com/mylesagnew/casaos-installation-deb13/actions/workflows/ci.yml/badge.svg)](https://github.com/mylesagnew/casaos-installation-deb13/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
![Debian 13](https://img.shields.io/badge/Debian-13%20trixie-A81D33?logo=debian&logoColor=white)

A single Bash script that turns a fresh **Debian 13 (trixie)** host into a [CasaOS](https://casaos.io) home server. It installs Docker Engine from Docker's signed apt repo and checks each download before it runs anything.

CasaOS's own one-liner (`curl … | bash`) works, but you can't see what it will do, it doesn't check where Docker comes from, and it leaves nothing to audit afterwards. This wrapper:

- shows you the plan and **asks before changing anything**, with a `--dry-run` you can run as a normal user
- trusts Docker's apt key **only if its fingerprint matches** the one Docker publishes
- **never pipes the CasaOS installer into a shell.** It downloads it, records its SHA-256, and can refuse to run it unless the hash matches a version you pinned
- writes a full log to `/var/log/casaos-installer.log`
- is safe to re-run, and won't reinstall CasaOS or Docker if they are already there

It's for homelab and self-hosting boxes: a fresh VM, a mini-PC, a spare machine.

---

## Quick start

```bash
git clone https://github.com/mylesagnew/casaos-installation-deb13.git
cd casaos-installation-deb13
less install_casaos_debian13.sh              # read it first; it runs as root
bash install_casaos_debian13.sh --dry-run    # see the plan; changes nothing
sudo bash install_casaos_debian13.sh         # install (asks before it starts)
```

When it finishes, open the URL it prints (normally `http://<host-ip>`) and **create the CasaOS admin account straight away**. Until you do, anyone who can reach the page can claim it.

## Requirements

| | |
|---|---|
| OS | Debian 13 (trixie). Anything else is refused. |
| Architecture | amd64, arm64 or armhf |
| Init | systemd (so not a plain container) |
| Access | root or `sudo` |
| Network | outbound HTTPS to `deb.debian.org`, `download.docker.com`, `get.casaos.io`, `github.com`, and Docker Hub (for the `hello-world` check) |
| Resources | CasaOS asks for at least 400 MB RAM and 5 GB free disk |
| Port | TCP 80 free. If it is taken, CasaOS picks another port and the script prints it. |

## What it does

1. **Checks** (read-only): root, Debian 13, architecture, systemd, Docker or CasaOS already installed, whether port 80 is in use.
2. **Shows the plan** and waits for `y`. With no terminal it stops unless you pass `--yes`.
3. `apt-get update` and `upgrade` (skip with `--skip-upgrade`), then installs `ca-certificates curl gnupg wget tar`.
4. **Removes** distro packages that clash with Docker CE, but only those actually installed: `docker.io docker-doc docker-compose podman-docker containerd runc`.
5. Downloads Docker's apt key, **checks its fingerprint** `9DC8 5822 9FC7 DD38 854A E2D8 8D81 803C 0EBF CD88`, installs it to `/etc/apt/keyrings/docker.asc`, and writes `/etc/apt/sources.list.d/docker.sources`.
6. Installs `docker-ce`, the CLI, containerd, and the buildx and compose plugins. Enables Docker, then runs `hello-world` and removes the image (skip with `--skip-hello-world`).
7. Downloads the CasaOS installer to a temp file, **logs its SHA-256** (and checks it against `--casaos-sha256` if you gave one), then runs it.
8. Enables the `casaos` service and prints the URL, using the real port from `/etc/casaos/gateway.ini`.

## Usage

```text
sudo bash install_casaos_debian13.sh [options]

  -n, --dry-run            Show what would be done and change nothing (no root needed)
  -y, --yes                Do not ask for confirmation (required without a terminal)
      --skip-upgrade       Do not run 'apt-get upgrade' first
      --skip-hello-world   Do not pull and run Docker's hello-world image
      --casaos-sha256 HEX  Refuse to run the CasaOS installer unless its SHA-256 matches
      --casaos-script FILE Run a CasaOS installer you already downloaded and reviewed
      --log FILE           Write the log here (default: /var/log/casaos-installer.log)
      --no-log             Do not write a log file
  -h, --help               Show this help
  -V, --version            Show the version
```

### Examples

**Unattended** (cloud-init, Ansible, a provisioning script):

```bash
sudo bash install_casaos_debian13.sh --yes
```

**Pin the CasaOS installer.** Every run logs the hash of the installer it ran. Pass that hash on later runs so a changed upstream script is refused, not silently run:

```bash
sudo grep 'installer SHA-256' /var/log/casaos-installer.log
sudo bash install_casaos_debian13.sh --yes --casaos-sha256 <that hash>
```

The pin applies to `get.casaos.io` itself. The CasaOS installer then downloads its own release tarballs from GitHub, and this script does not check those.

**Review the CasaOS installer yourself first**, for example for a change-controlled environment:

```bash
curl --proto '=https' -fsSL https://get.casaos.io -o casaos-install.sh
less casaos-install.sh
sudo bash install_casaos_debian13.sh --casaos-script ./casaos-install.sh
```

**Restricted networks.** If Docker Hub is blocked, add `--skip-hello-world`. If the host is already patched by your own process, add `--skip-upgrade`.

### Example output (abridged)

```text
[2026-12-07 10:02:11] Operating system: Debian GNU/Linux 13 (trixie)
[2026-12-07 10:02:11] Architecture: amd64
[2026-12-07 10:02:11] Plan:
  - Upgrade all installed packages (apt-get upgrade)
  - Install: ca-certificates curl gnupg wget tar
  - Add the Docker apt repo (key fingerprint 9DC858229FC7DD38854AE2D88D81803C0EBFCD88) and install Docker Engine
  - Download and run the CasaOS installer from https://get.casaos.io
Proceed? [y/N] y
[2026-12-07 10:03:40] Docker signing key verified (9DC858229FC7DD38854AE2D88D81803C0EBFCD88).
[2026-12-07 10:03:52] Docker works: hello-world ran and was removed.
[2026-12-07 10:03:53] CasaOS installer SHA-256: 3f0c…e91a
[2026-12-07 10:05:02] The CasaOS service is running.
[2026-12-07 10:05:02] Open http://192.168.1.50 and finish the setup wizard. Create the admin account straight away.
```

Exit codes: `0` success (or help/version/dry run), `1` a check failed, you declined, or a step failed. The error names the failing line, and the log has the rest.

## Security considerations

### Threat model

The script runs as root and installs software that is itself root-equivalent (Docker). It defends against **tampered or broken downloads**. It does not defend against a compromised upstream project.

| Risk | What the script does | What is left to you |
|---|---|---|
| Docker's apt key swapped (mirror, proxy, captive portal) | Refuses any key whose primary fingerprint isn't Docker's published one, or any file with more than one key | — |
| CasaOS installer truncated mid-download | Downloads to a file first, so a partial script never runs | — |
| CasaOS installer changed upstream | Logs the hash every run; `--casaos-sha256` refuses a changed one | Pin it, or review it with `--casaos-script` |
| Downgrade to plain HTTP | All downloads use `--proto =https --tlsv1.2`, redirects included | — |
| Hostile `/etc/os-release` | Parsed with `grep`, never `source`d | — |
| Running half-configured | `set -Eeuo pipefail`; every step is checked and stops on failure | — |
| Unattended surprise removals | Shows the plan; without a terminal, needs `--yes` | — |

**What the upstream CasaOS installer does after it starts** (from reading `get.casaos.io` v0.4.16; this script does not change it):

- It looks up your country with a plain-HTTP request to `ipconfig.io`, with `ifconfig.io` as a fallback, to pick a download mirror.
- It downloads its uninstaller with `curl -k`, which skips TLS certificate checks.
- It installs extra packages (samba, udevil, mergerfs, smartmontools and others) and rclone.

If any of that is a problem for your environment, review the script and run it with `--casaos-script`, or don't use CasaOS.

### After install

- **The CasaOS UI is plain HTTP and controls Docker, so it is effectively root on the host.** Keep it on your LAN or behind a VPN (WireGuard, Tailscale). Never port-forward it to the internet.
- Create the admin account immediately and use a strong, unique password.
- Use a **dedicated host**. The script upgrades every package and removes distro Docker packages.
- Anyone in the `docker` group is root-equivalent. Don't add users to it casually.

### Reporting a vulnerability

Report problems with this script privately through [GitHub security advisories](https://github.com/mylesagnew/casaos-installation-deb13/security/advisories/new). See [SECURITY.md](SECURITY.md). Report CasaOS issues upstream at [IceWhaleTech/CasaOS](https://github.com/IceWhaleTech/CasaOS).

## Update

```bash
sudo casaos-upgrade          # CasaOS
sudo apt-get update && sudo apt-get upgrade   # Docker and the rest of the system
```

Re-running this script is also safe: it refreshes the Docker repo and skips CasaOS if it is installed.

## Uninstall / rollback

CasaOS ships its own uninstaller:

```bash
sudo casaos-uninstall
```

That removes CasaOS but leaves Docker. To remove Docker too (this **deletes all containers, images and volumes**):

```bash
sudo apt-get purge -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
sudo rm -rf /var/lib/docker /var/lib/containerd
sudo rm -f /etc/apt/sources.list.d/docker.sources /etc/apt/sources.list.d/docker.list /etc/apt/keyrings/docker.asc
```

## Upgrading from version 1

Version 2 changes two defaults:

- **It asks before it starts.** Scripts that ran v1 unattended must add `--yes`.
- The Docker repo moves from `docker.list` to the deb822 `docker.sources` format that Docker now documents. The old file is removed automatically, but only if it points at `download.docker.com`.

See [CHANGELOG.md](CHANGELOG.md).

## Development

```bash
shellcheck -x install_casaos_debian13.sh tests/install.bats
bats tests/
```

The tests source the script and stub every command that would change the system, so they are safe to run anywhere (macOS included). CI runs ShellCheck, then the tests and a root dry run inside a real `debian:trixie` container. See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE) © 2025 Myles Agnew. CasaOS and Docker are separate projects with their own licenses.
