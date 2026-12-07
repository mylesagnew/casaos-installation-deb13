#!/usr/bin/env bash
#
# install_casaos_debian13.sh: install Docker Engine and CasaOS on Debian 13 (trixie).
#
# https://github.com/mylesagnew/casaos-installation-deb13
# SPDX-License-Identifier: MIT
#
# Run it as root on a dedicated host. Start with --dry-run to see the plan;
# --dry-run changes nothing and can run as a normal user.
#
# What this script trusts, and how it checks each source:
#   * Debian's own apt sources: checked by apt's normal signature checks.
#   * download.docker.com: the signing key is downloaded over HTTPS and its
#     primary fingerprint must match DOCKER_KEY_FPR below before apt trusts it.
#   * get.casaos.io: downloaded to a file (never piped into bash), its SHA-256
#     is logged, and with --casaos-sha256 it must match before it runs. You can
#     also review a copy yourself and pass it with --casaos-script.

# Script version, reported by --version.
readonly SCRIPT_VERSION="2.0.0"

# Docker's apt signing key. The fingerprint comes from Docker's install docs
# (https://docs.docker.com/engine/install/debian/). Never accept a different one.
readonly DOCKER_KEY_URL="https://download.docker.com/linux/debian/gpg"
readonly DOCKER_KEY_FPR="9DC858229FC7DD38854AE2D88D81803C0EBFCD88"
readonly DOCKER_REPO_URL="https://download.docker.com/linux/debian"
readonly DOCKER_KEYRING="/etc/apt/keyrings/docker.asc"
readonly DOCKER_SOURCES="/etc/apt/sources.list.d/docker.sources"

# Distro packages that clash with docker-ce (Docker's documented list).
CONFLICTING_PKGS=(docker.io docker-doc docker-compose podman-docker containerd runc)
DOCKER_PKGS=(docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin)
BASE_PKGS=(ca-certificates curl gnupg wget tar)

readonly CASAOS_INSTALLER_URL="https://get.casaos.io"

# These are paths rather than constants so the tests can point them at fixtures.
OS_RELEASE_FILE="/etc/os-release"
CASAOS_GATEWAY_INI="/etc/casaos/gateway.ini"
SYSTEMD_RUN_DIR="/run/systemd/system"
LOG_FILE="/var/log/casaos-installer.log"
DOCKER_LEGACY_LIST="/etc/apt/sources.list.d/docker.list"

# Options, set by parse_args.
ASSUME_YES=0
DRY_RUN=0
SKIP_UPGRADE=0
SKIP_HELLO_WORLD=0
NO_LOG=0
CASAOS_SHA256=""
CASAOS_SCRIPT=""

# Set by the checks.
WORK_DIR=""
DOCKER_PRESENT=0
CASAOS_PRESENT=0
INSTALLED_CONFLICTS=()

C_RED="" C_GREEN="" C_YELLOW="" C_RESET=""

###############################################################################
# Output
###############################################################################

setup_colors() {
    if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
        C_RED=$'\033[0;31m' C_GREEN=$'\033[0;32m' C_YELLOW=$'\033[1;33m' C_RESET=$'\033[0m'
    fi
}

_log() { printf '%s[%s] %s%s\n' "$1" "$(date '+%Y-%m-%d %H:%M:%S')" "$2" "$C_RESET"; }
info() { _log "$C_YELLOW" "$*"; }
ok() { _log "$C_GREEN" "$*"; }
warn() { _log "$C_YELLOW" "WARNING: $*" >&2; }
die() {
    _log "$C_RED" "ERROR: $*" >&2
    exit 1
}

# Run a command that changes the system. In --dry-run, only print it.
run_cmd() {
    if ((DRY_RUN)); then
        printf '  [dry-run] %s\n' "$*"
    else
        "$@"
    fi
}

# Non-interactive apt-get. The lock timeout waits for unattended-upgrades
# instead of failing, and --force-confold keeps any config files you edited.
apt_get() {
    run_cmd env DEBIAN_FRONTEND=noninteractive apt-get -y -q \
        -o DPkg::Lock::Timeout=300 \
        -o Dpkg::Options::=--force-confdef \
        -o Dpkg::Options::=--force-confold \
        "$@"
}

usage() {
    cat <<EOF
Usage: sudo bash $(basename "$0") [options]

Install Docker Engine (from Docker's signed apt repo) and CasaOS on Debian 13.

Options:
  -n, --dry-run            Show what would be done and change nothing (no root needed)
  -y, --yes                Do not ask for confirmation (required without a terminal)
      --skip-upgrade       Do not run 'apt-get upgrade' first
      --skip-hello-world   Do not pull and run Docker's hello-world image
      --casaos-sha256 HEX  Refuse to run the CasaOS installer unless its SHA-256 matches
      --casaos-script FILE Run a CasaOS installer you already downloaded and reviewed
      --log FILE           Write the log here (default: $LOG_FILE)
      --no-log             Do not write a log file
  -h, --help               Show this help
  -V, --version            Show the version

Examples:
  bash $(basename "$0") --dry-run
  sudo bash $(basename "$0")
  sudo bash $(basename "$0") --yes --casaos-sha256 <hash from a previous run>
EOF
}

###############################################################################
# Arguments
###############################################################################

parse_args() {
    while (($#)); do
        case "$1" in
        -n | --dry-run) DRY_RUN=1 ;;
        -y | --yes) ASSUME_YES=1 ;;
        --skip-upgrade) SKIP_UPGRADE=1 ;;
        --skip-hello-world) SKIP_HELLO_WORLD=1 ;;
        --no-log) NO_LOG=1 ;;
        --casaos-sha256)
            [[ $# -ge 2 ]] || die "--casaos-sha256 needs a value"
            CASAOS_SHA256="$(printf '%s' "$2" | tr '[:upper:]' '[:lower:]')"
            [[ "$CASAOS_SHA256" =~ ^[0-9a-f]{64}$ ]] || die "--casaos-sha256 must be 64 hex characters"
            shift
            ;;
        --casaos-script)
            [[ $# -ge 2 ]] || die "--casaos-script needs a file"
            CASAOS_SCRIPT="$2"
            shift
            ;;
        --log)
            [[ $# -ge 2 && -n "$2" ]] || die "--log needs a file"
            LOG_FILE="$2"
            shift
            ;;
        -h | --help)
            usage
            exit 0
            ;;
        -V | --version)
            printf '%s\n' "$SCRIPT_VERSION"
            exit 0
            ;;
        *) die "Unknown option: $1 (see --help)" ;;
        esac
        shift
    done

    if [[ -n "$CASAOS_SCRIPT" ]]; then
        [[ -f "$CASAOS_SCRIPT" && -r "$CASAOS_SCRIPT" ]] ||
            die "--casaos-script: not a readable file: $CASAOS_SCRIPT"
    fi
}

###############################################################################
# Checks (read-only)
###############################################################################

# Read one KEY=value from os-release without sourcing it, so the file is
# parsed and never run as code.
os_release_value() {
    local key="$1" line value
    line="$(grep -E "^${key}=" "$OS_RELEASE_FILE" 2>/dev/null | head -n 1)" || true
    value="${line#*=}"
    value="${value#\"}"
    value="${value%\"}"
    value="${value#\'}"
    value="${value%\'}"
    printf '%s' "$value"
}

check_root() {
    if [[ "$(id -u)" -ne 0 ]]; then
        if ((DRY_RUN)); then
            warn "Not running as root. A dry run is fine; the real install needs root."
        else
            die "This script must be run as root (try: sudo bash $0)."
        fi
    fi
}

check_os() {
    [[ -r "$OS_RELEASE_FILE" ]] || die "Cannot read $OS_RELEASE_FILE; is this Debian?"
    local id codename pretty
    id="$(os_release_value ID)"
    codename="$(os_release_value VERSION_CODENAME)"
    pretty="$(os_release_value PRETTY_NAME)"
    # The Docker repo below is pinned to trixie, so nothing else is accepted.
    if [[ "$id" != "debian" || "$codename" != "trixie" ]]; then
        die "This script supports Debian 13 (trixie) only. Detected: ${pretty:-unknown}."
    fi
    ok "Operating system: $pretty"
}

check_arch() {
    local arch
    arch="$(dpkg --print-architecture 2>/dev/null)" || die "dpkg not found; is this Debian?"
    case "$arch" in
    amd64 | arm64 | armhf) ok "Architecture: $arch" ;;
    *) die "Unsupported architecture: $arch (Docker and CasaOS support amd64, arm64 and armhf)." ;;
    esac
}

check_systemd() {
    if [[ ! -d "$SYSTEMD_RUN_DIR" ]]; then
        if ((DRY_RUN)); then
            warn "systemd is not running here (a container?). The real install needs it."
        else
            die "systemd is not running. Docker and CasaOS need systemd services."
        fi
    fi
}

pkg_installed() {
    dpkg-query -W -f='${Status}' "$1" 2>/dev/null | grep -q 'install ok installed'
}

check_existing() {
    local pkg
    INSTALLED_CONFLICTS=()
    for pkg in "${CONFLICTING_PKGS[@]}"; do
        if pkg_installed "$pkg"; then INSTALLED_CONFLICTS+=("$pkg"); fi
    done
    if pkg_installed docker-ce; then DOCKER_PRESENT=1; fi
    if [[ -f "$CASAOS_GATEWAY_INI" ]] || command -v casaos >/dev/null 2>&1; then
        CASAOS_PRESENT=1
    fi
}

check_port() {
    # The CasaOS installer moves to another port if 80 is taken. Warn so the
    # change is not a surprise; the real port is printed at the end.
    if command -v ss >/dev/null 2>&1 && [[ -n "$(ss -Hltn 'sport = :80' 2>/dev/null)" ]]; then
        warn "Something is already listening on TCP port 80. CasaOS will pick another port."
    fi
}

###############################################################################
# Plan and confirmation
###############################################################################

print_plan() {
    info "Plan:"
    if ((SKIP_UPGRADE)); then
        printf '  - Skip the system upgrade (--skip-upgrade)\n'
    else
        printf '  - Upgrade all installed packages (apt-get upgrade)\n'
    fi
    printf '  - Install: %s\n' "${BASE_PKGS[*]}"
    if ((${#INSTALLED_CONFLICTS[@]})); then
        printf '  - REMOVE clashing packages: %s\n' "${INSTALLED_CONFLICTS[*]}"
    fi
    if ((DOCKER_PRESENT)); then
        printf '  - Docker Engine is already installed: refresh the repo and upgrade it\n'
    else
        printf '  - Add the Docker apt repo (key fingerprint %s) and install Docker Engine\n' "$DOCKER_KEY_FPR"
    fi
    if ((CASAOS_PRESENT)); then
        printf '  - CasaOS is already installed: skip it (use casaos-upgrade to update it)\n'
    else
        printf '  - Download and run the CasaOS installer from %s\n' "${CASAOS_SCRIPT:-$CASAOS_INSTALLER_URL}"
    fi
}

confirm() {
    if ((ASSUME_YES || DRY_RUN)); then return 0; fi
    if [[ ! -t 0 ]]; then
        die "No terminal to ask for confirmation. Re-run with --yes to proceed unattended."
    fi
    local answer
    read -r -p "Proceed? [y/N] " answer
    [[ "$answer" =~ ^[Yy]([Ee][Ss])?$ ]] || die "Aborted; nothing was changed."
}

###############################################################################
# Install steps
###############################################################################

# Download a URL over HTTPS only, with TLS 1.2 or later. Redirects must stay
# on HTTPS too.
fetch() {
    curl --proto '=https' --tlsv1.2 -fsSL --retry 3 --connect-timeout 15 -o "$2" "$1"
}

# Check that a key file holds exactly one public key and that its primary
# fingerprint is the expected one. Returns non-zero otherwise.
verify_key_fingerprint() {
    local file="$1" expected="$2" home colons pubs fpr
    home="$(mktemp -d)"
    colons="$(GNUPGHOME="$home" gpg --batch --quiet --with-colons --show-keys "$file" 2>/dev/null)" || {
        rm -rf "$home"
        return 1
    }
    rm -rf "$home"
    pubs="$(printf '%s\n' "$colons" | grep -c '^pub:')" || true
    # The first fpr line after the pub line is the primary key's fingerprint.
    fpr="$(printf '%s\n' "$colons" | awk -F: '$1 == "fpr" { print $10; exit }')"
    [[ "$pubs" -eq 1 && "$fpr" == "$expected" ]]
}

system_upgrade() {
    info "Updating package lists..."
    apt_get update
    if ((SKIP_UPGRADE)); then
        info "Skipping the system upgrade (--skip-upgrade)."
    else
        info "Upgrading installed packages..."
        apt_get upgrade
    fi
    info "Installing base packages: ${BASE_PKGS[*]}"
    apt_get install "${BASE_PKGS[@]}"
    ok "Base packages are installed."
}

install_docker_repo() {
    info "Adding Docker's apt signing key..."
    if ((DRY_RUN)); then
        printf '  [dry-run] download %s, check fingerprint %s, install as %s\n' \
            "$DOCKER_KEY_URL" "$DOCKER_KEY_FPR" "$DOCKER_KEYRING"
    else
        fetch "$DOCKER_KEY_URL" "$WORK_DIR/docker.asc" || die "Could not download $DOCKER_KEY_URL"
        verify_key_fingerprint "$WORK_DIR/docker.asc" "$DOCKER_KEY_FPR" ||
            die "Docker's signing key does not match fingerprint $DOCKER_KEY_FPR. Not trusting it."
        install -d -m 0755 /etc/apt/keyrings
        install -m 0644 -o root -g root "$WORK_DIR/docker.asc" "$DOCKER_KEYRING"
    fi
    ok "Docker signing key verified ($DOCKER_KEY_FPR)."

    local arch sources
    arch="$(dpkg --print-architecture)"
    sources="Types: deb
URIs: $DOCKER_REPO_URL
Suites: trixie
Components: stable
Architectures: $arch
Signed-By: $DOCKER_KEYRING"
    if ((DRY_RUN)); then
        printf '  [dry-run] write %s:\n%s\n' "$DOCKER_SOURCES" "$(printf '%s\n' "$sources" | sed 's/^/      /')"
    else
        printf '%s\n' "$sources" >"$WORK_DIR/docker.sources"
        install -m 0644 -o root -g root "$WORK_DIR/docker.sources" "$DOCKER_SOURCES"
    fi

    # Version 1 of this script wrote the one-line docker.list format. Two
    # entries for the same repo make apt warn, so remove the old one. Only a
    # file that points at Docker's repo is touched.
    if [[ -f "$DOCKER_LEGACY_LIST" ]] && grep -q 'download.docker.com' "$DOCKER_LEGACY_LIST"; then
        info "Removing the old $DOCKER_LEGACY_LIST (replaced by $DOCKER_SOURCES)."
        run_cmd rm -f "$DOCKER_LEGACY_LIST"
    fi
}

install_docker() {
    info "Setting up Docker Engine..."
    if ((${#INSTALLED_CONFLICTS[@]})); then
        info "Removing clashing packages: ${INSTALLED_CONFLICTS[*]}"
        apt_get remove "${INSTALLED_CONFLICTS[@]}"
    fi
    install_docker_repo
    apt_get update
    apt_get install "${DOCKER_PKGS[@]}"
    run_cmd systemctl enable --now docker
    if ((!DRY_RUN)); then
        systemctl is-active --quiet docker || die "The docker service did not start (see: journalctl -u docker)."
    fi
    ok "Docker Engine is installed and running."

    if ((SKIP_HELLO_WORLD)); then
        info "Skipping the hello-world check (--skip-hello-world)."
    elif ((DRY_RUN)); then
        printf '  [dry-run] docker run --rm hello-world\n'
    else
        docker run --rm hello-world >/dev/null || die "Docker could not run hello-world (no access to Docker Hub? try --skip-hello-world)."
        docker image rm hello-world >/dev/null 2>&1 || true
        ok "Docker works: hello-world ran and was removed."
    fi
}

install_casaos() {
    if ((CASAOS_PRESENT)); then
        info "CasaOS is already installed. Skipping it; run 'sudo casaos-upgrade' to update it."
        return 0
    fi

    local installer
    if [[ -n "$CASAOS_SCRIPT" ]]; then
        installer="$CASAOS_SCRIPT"
        info "Using the CasaOS installer you supplied: $installer"
    elif ((DRY_RUN)); then
        printf '  [dry-run] download %s, log its SHA-256, run it with bash\n' "$CASAOS_INSTALLER_URL"
        return 0
    else
        installer="$WORK_DIR/casaos-install.sh"
        info "Downloading the CasaOS installer from $CASAOS_INSTALLER_URL..."
        # Saved to a file first: a dropped connection cannot leave a half-run
        # script, and the hash below records exactly what ran.
        fetch "$CASAOS_INSTALLER_URL" "$installer" || die "Could not download $CASAOS_INSTALLER_URL"
    fi

    local actual
    actual="$(sha256sum "$installer" | awk '{print $1}')"
    info "CasaOS installer SHA-256: $actual"
    if [[ -n "$CASAOS_SHA256" ]]; then
        [[ "$actual" == "$CASAOS_SHA256" ]] ||
            die "CasaOS installer hash mismatch (expected $CASAOS_SHA256). Not running it."
        ok "CasaOS installer hash matches --casaos-sha256."
    else
        warn "The CasaOS installer is not pinned. To pin this exact version next time, pass --casaos-sha256 $actual"
    fi

    info "Running the CasaOS installer (it may clear the screen; the log keeps everything)..."
    run_cmd bash "$installer" || die "The CasaOS installer failed."
    ok "The CasaOS installer finished."
}

start_casaos() {
    run_cmd systemctl enable --now casaos
    if ((!DRY_RUN)); then
        systemctl is-active --quiet casaos || die "The casaos service is not running (see: journalctl -u casaos)."
    fi
    ok "The CasaOS service is running."
}

# The port CasaOS's gateway listens on. 80 unless the installer had to move it.
casaos_port() {
    local port=""
    if [[ -r "$CASAOS_GATEWAY_INI" ]]; then
        port="$(grep -E '^[[:space:]]*port[[:space:]]*=' "$CASAOS_GATEWAY_INI" | head -n 1 | tr -dc '0-9')" || true
    fi
    printf '%s' "${port:-80}"
}

host_ip() {
    local ip=""
    ip="$(hostname -I 2>/dev/null | awk '{print $1}')" || true
    if [[ -z "$ip" ]] && command -v ip >/dev/null 2>&1; then
        ip="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for (i = 1; i < NF; i++) if ($i == "src") print $(i + 1)}')" || true
    fi
    printf '%s' "${ip:-<host-ip>}"
}

print_summary() {
    local port url
    port="$(casaos_port)"
    url="http://$(host_ip)"
    [[ "$port" == "80" ]] || url="$url:$port"
    ok "CasaOS installation complete."
    info "Open $url and finish the setup wizard. Create the admin account straight away."
    info "Keep the UI on your LAN or behind a VPN. It is plain HTTP and controls Docker (root)."
    info "Status: sudo systemctl status casaos    Update: sudo casaos-upgrade"
}

###############################################################################
# Main
###############################################################################

cleanup() {
    if [[ -n "$WORK_DIR" && -d "$WORK_DIR" ]]; then rm -rf "$WORK_DIR"; fi
}

on_error() {
    _log "$C_RED" "ERROR: failed at line $1: $2" >&2
    if ((!NO_LOG && !DRY_RUN)); then _log "$C_RED" "Full log: $LOG_FILE" >&2; fi
}

start_log() {
    if ((NO_LOG || DRY_RUN)); then return 0; fi
    # 0640: apt output can name hosts and mirrors; no need for everyone to read it.
    (umask 027 && touch "$LOG_FILE") || die "Cannot write the log file $LOG_FILE (use --log or --no-log)."
    exec > >(tee -a "$LOG_FILE") 2>&1
    info "install_casaos_debian13.sh $SCRIPT_VERSION, logging to $LOG_FILE"
}

main() {
    set -Eeuo pipefail
    umask 022
    setup_colors
    parse_args "$@"
    trap 'on_error "$LINENO" "$BASH_COMMAND"' ERR
    trap cleanup EXIT

    check_root
    start_log
    if ((DRY_RUN)); then info "Dry run: nothing will be changed."; fi
    check_os
    check_arch
    check_systemd
    check_existing
    # A CasaOS that is already installed is itself the listener on port 80.
    if ((!CASAOS_PRESENT)); then check_port; fi
    print_plan
    confirm

    WORK_DIR="$(mktemp -d)"
    system_upgrade
    install_docker
    install_casaos
    start_casaos
    print_summary
}

# Run main only when executed, so the tests can source this file.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
