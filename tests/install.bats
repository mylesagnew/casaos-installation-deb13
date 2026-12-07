#!/usr/bin/env bats
#
# Unit tests for install_casaos_debian13.sh. They never touch the real system:
# the script is sourced (main does not run), its paths point at fixtures, and
# every command that would change the host is replaced by a stub that only
# records that it was called.
#
# SC2016: stub bodies are single-quoted on purpose; they expand in the stub.
# SC2034: tests set the script's globals, which shellcheck cannot see used.
# shellcheck disable=SC2016,SC2034

SCRIPT="${BATS_TEST_DIRNAME}/../install_casaos_debian13.sh"
FIXTURES="${BATS_TEST_DIRNAME}/fixtures"

# Write an executable stub to $STUB_BIN that logs its name and arguments.
stub() {
    local name="$1" body="${2:-}"
    printf '#!/usr/bin/env bash\necho "%s $*" >>"$CALLS"\n%s\n' "$name" "$body" >"$STUB_BIN/$name"
    chmod +x "$STUB_BIN/$name"
}

setup() {
    STUB_BIN="$BATS_TEST_TMPDIR/bin"
    CALLS="$BATS_TEST_TMPDIR/calls"
    export CALLS
    mkdir -p "$STUB_BIN"
    : >"$CALLS"

    # Commands that change the system: record only.
    for cmd in apt-get systemctl docker install curl; do stub "$cmd"; done
    stub id 'echo 1000'
    stub dpkg 'echo amd64'
    stub dpkg-query 'exit 1'
    stub ss 'exit 0'
    stub hostname 'echo 192.0.2.10'
    export PATH="$STUB_BIN:$PATH"

    # shellcheck source=/dev/null
    source "$SCRIPT"
    OS_RELEASE_FILE="$FIXTURES/os-release-trixie"
    CASAOS_GATEWAY_INI="$BATS_TEST_TMPDIR/gateway.ini"
    SYSTEMD_RUN_DIR="$BATS_TEST_TMPDIR/systemd"
    DOCKER_LEGACY_LIST="$BATS_TEST_TMPDIR/docker.list"
    mkdir -p "$SYSTEMD_RUN_DIR"
}

# --- Command line -----------------------------------------------------------

@test "--help prints usage and exits 0" {
    run bash "$SCRIPT" --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"--dry-run"* ]]
    [[ "$output" == *"--casaos-sha256"* ]]
}

@test "--version prints the version" {
    run bash "$SCRIPT" --version
    [ "$status" -eq 0 ]
    [ "$output" = "$SCRIPT_VERSION" ]
}

@test "an unknown option is rejected" {
    run bash "$SCRIPT" --bogus
    [ "$status" -eq 1 ]
    [[ "$output" == *"Unknown option: --bogus"* ]]
}

@test "--casaos-sha256 rejects a value that is not 64 hex characters" {
    run parse_args --casaos-sha256 abc123
    [ "$status" -eq 1 ]
    run parse_args --casaos-sha256 "$(printf 'g%.0s' {1..64})"
    [ "$status" -eq 1 ]
}

@test "--casaos-sha256 accepts upper case and stores lower case" {
    parse_args --casaos-sha256 "$(printf 'AB%.0s' {1..32})"
    [ "$CASAOS_SHA256" = "$(printf 'ab%.0s' {1..32})" ]
}

@test "options that need a value fail without one" {
    run parse_args --casaos-sha256
    [ "$status" -eq 1 ]
    run parse_args --casaos-script
    [ "$status" -eq 1 ]
    run parse_args --log
    [ "$status" -eq 1 ]
}

@test "--casaos-script must be a readable file" {
    run parse_args --casaos-script "$BATS_TEST_TMPDIR/missing.sh"
    [ "$status" -eq 1 ]
    [[ "$output" == *"not a readable file"* ]]
}

# --- Checks -----------------------------------------------------------------

@test "os-release values are read with quotes stripped" {
    [ "$(os_release_value ID)" = "debian" ]
    [ "$(os_release_value VERSION_CODENAME)" = "trixie" ]
    [ "$(os_release_value PRETTY_NAME)" = "Debian GNU/Linux 13 (trixie)" ]
    [ "$(os_release_value NOPE)" = "" ]
}

@test "os-release is parsed, never executed" {
    export MARKER="$BATS_TEST_TMPDIR/pwned"
    OS_RELEASE_FILE="$FIXTURES/os-release-hostile"
    run check_os
    [ "$status" -eq 0 ]
    [ ! -e "$MARKER" ]
}

@test "check_os accepts Debian 13 trixie" {
    run check_os
    [ "$status" -eq 0 ]
}

@test "check_os rejects Debian 12" {
    OS_RELEASE_FILE="$FIXTURES/os-release-bookworm"
    run check_os
    [ "$status" -eq 1 ]
    [[ "$output" == *"Debian 13 (trixie) only"* ]]
}

@test "check_os rejects Ubuntu" {
    OS_RELEASE_FILE="$FIXTURES/os-release-ubuntu"
    run check_os
    [ "$status" -eq 1 ]
}

@test "check_os fails when os-release is missing" {
    OS_RELEASE_FILE="$BATS_TEST_TMPDIR/none"
    run check_os
    [ "$status" -eq 1 ]
}

@test "check_arch accepts amd64 and rejects i386" {
    run check_arch
    [ "$status" -eq 0 ]
    stub dpkg 'echo i386'
    run check_arch
    [ "$status" -eq 1 ]
    [[ "$output" == *"Unsupported architecture: i386"* ]]
}

@test "check_root refuses a non-root user" {
    run check_root
    [ "$status" -eq 1 ]
    [[ "$output" == *"must be run as root"* ]]
}

@test "check_root lets a non-root user do a dry run" {
    DRY_RUN=1
    run check_root
    [ "$status" -eq 0 ]
    [[ "$output" == *"WARNING"* ]]
}

@test "check_systemd fails without systemd unless dry run" {
    SYSTEMD_RUN_DIR="$BATS_TEST_TMPDIR/absent"
    run check_systemd
    [ "$status" -eq 1 ]
    DRY_RUN=1
    run check_systemd
    [ "$status" -eq 0 ]
}

@test "check_existing finds only installed clashing packages" {
    stub dpkg-query '{ [ "$3" = docker.io ] || [ "$3" = runc ]; } && echo "install ok installed"'
    check_existing
    [ "${INSTALLED_CONFLICTS[*]}" = "docker.io runc" ]
    [ "$DOCKER_PRESENT" -eq 0 ]
    [ "$CASAOS_PRESENT" -eq 0 ]
}

@test "check_existing detects an existing CasaOS" {
    echo "port=80" >"$CASAOS_GATEWAY_INI"
    check_existing
    [ "$CASAOS_PRESENT" -eq 1 ]
}

# --- Docker key -------------------------------------------------------------

@test "Docker's real key matches the pinned fingerprint" {
    run verify_key_fingerprint "$FIXTURES/docker.asc" "$DOCKER_KEY_FPR"
    [ "$status" -eq 0 ]
}

@test "a key with a different fingerprint is rejected" {
    run verify_key_fingerprint "$FIXTURES/docker.asc" "0000000000000000000000000000000000000000"
    [ "$status" -ne 0 ]
}

@test "a file that is not a key is rejected" {
    echo "<html>captive portal</html>" >"$BATS_TEST_TMPDIR/bad.asc"
    run verify_key_fingerprint "$BATS_TEST_TMPDIR/bad.asc" "$DOCKER_KEY_FPR"
    [ "$status" -ne 0 ]
}

# --- Confirmation -----------------------------------------------------------

@test "confirm refuses to proceed without a terminal or --yes" {
    run confirm </dev/null
    [ "$status" -eq 1 ]
    [[ "$output" == *"--yes"* ]]
}

@test "confirm proceeds with --yes" {
    ASSUME_YES=1
    run confirm </dev/null
    [ "$status" -eq 0 ]
}

# --- CasaOS installer -------------------------------------------------------

make_installer() {
    INSTALLER="$BATS_TEST_TMPDIR/casaos-install.sh"
    printf '#!/bin/bash\ntouch "%s/installer-ran"\n' "$BATS_TEST_TMPDIR" >"$INSTALLER"
    INSTALLER_SHA="$(sha256sum "$INSTALLER" | awk '{print $1}')"
}

@test "a supplied CasaOS installer with the wrong hash does not run" {
    make_installer
    CASAOS_SCRIPT="$INSTALLER"
    CASAOS_SHA256="$(printf '0%.0s' {1..64})"
    run install_casaos
    [ "$status" -eq 1 ]
    [[ "$output" == *"hash mismatch"* ]]
    [ ! -e "$BATS_TEST_TMPDIR/installer-ran" ]
}

@test "a supplied CasaOS installer with the right hash runs" {
    make_installer
    CASAOS_SCRIPT="$INSTALLER"
    CASAOS_SHA256="$INSTALLER_SHA"
    run install_casaos
    [ "$status" -eq 0 ]
    [ -e "$BATS_TEST_TMPDIR/installer-ran" ]
}

@test "an unpinned installer runs and the log suggests a pin" {
    make_installer
    CASAOS_SCRIPT="$INSTALLER"
    run install_casaos
    [ "$status" -eq 0 ]
    [[ "$output" == *"--casaos-sha256 $INSTALLER_SHA"* ]]
}

@test "an existing CasaOS is not reinstalled" {
    CASAOS_PRESENT=1
    run install_casaos
    [ "$status" -eq 0 ]
    [[ "$output" == *"already installed"* ]]
    run grep -q curl "$CALLS"
    [ "$status" -ne 0 ]
}

# --- Docker repo ------------------------------------------------------------

@test "dry run writes a deb822 source pinned to trixie and the keyring" {
    DRY_RUN=1
    run install_docker_repo
    [ "$status" -eq 0 ]
    [[ "$output" == *"Suites: trixie"* ]]
    [[ "$output" == *"Signed-By: /etc/apt/keyrings/docker.asc"* ]]
    [[ "$output" == *"Architectures: amd64"* ]]
}

@test "an old docker.list pointing at Docker's repo is removed" {
    DRY_RUN=1
    echo "deb https://download.docker.com/linux/debian trixie stable" >"$DOCKER_LEGACY_LIST"
    run install_docker_repo
    [[ "$output" == *"[dry-run] rm -f $DOCKER_LEGACY_LIST"* ]]
}

@test "a docker.list for something else is left alone" {
    DRY_RUN=1
    echo "deb https://mirror.example/debian trixie main" >"$DOCKER_LEGACY_LIST"
    run install_docker_repo
    [[ "$output" != *"rm -f"* ]]
}

# --- Summary ----------------------------------------------------------------

@test "casaos_port defaults to 80 and reads the gateway config" {
    [ "$(casaos_port)" = "80" ]
    printf '[gateway]\nport=8089\n' >"$CASAOS_GATEWAY_INI"
    [ "$(casaos_port)" = "8089" ]
}

@test "the summary omits :80 and shows another port" {
    run print_summary
    [[ "$output" == *"http://192.0.2.10 "* ]]
    printf 'port=8089\n' >"$CASAOS_GATEWAY_INI"
    run print_summary
    [[ "$output" == *"http://192.0.2.10:8089"* ]]
}

# --- End to end (dry run) ---------------------------------------------------

@test "a full dry run changes nothing" {
    run main --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *"Dry run: nothing will be changed"* ]]
    printf '%s\n' "$output" | grep -Eq '^  \[dry-run\] .*apt-get .* upgrade$'
    [[ "$output" == *"[dry-run] systemctl enable --now docker"* ]]
    # Read-only commands may run; nothing that changes the system may.
    run grep -Eq '^(apt-get|systemctl|docker|install|curl) ' "$CALLS"
    [ "$status" -ne 0 ]
}

@test "--skip-upgrade leaves out apt-get upgrade" {
    run main --dry-run --skip-upgrade
    [ "$status" -eq 0 ]
    run grep -Eq 'apt-get .* upgrade$' <<<"$output"
    [ "$status" -ne 0 ]
}

@test "the plan lists clashing packages to remove" {
    stub dpkg-query '[ "$3" = docker.io ] && echo "install ok installed"'
    run main --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *"REMOVE clashing packages: docker.io"* ]]
    [[ "$output" == *"apt-get"*"remove docker.io"* ]]
}
