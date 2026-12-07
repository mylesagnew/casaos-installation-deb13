# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [2.0.0] - 2026-12-07

### Changed (breaking)

- The script now shows its plan and asks before changing anything. Without a
  terminal it stops unless `--yes` is given. Unattended v1 users must add `--yes`.
- The Docker repo is written in the deb822 format as `docker.sources`. An old
  `docker.list` that points at `download.docker.com` is removed.

### Security

- Docker's apt signing key is trusted only if its primary fingerprint matches
  `9DC858229FC7DD38854AE2D88D81803C0EBFCD88` and the file holds exactly one key.
- The CasaOS installer is downloaded to a file instead of piped into `bash`.
  Its SHA-256 is logged, and `--casaos-sha256` refuses a different one.
- All downloads are HTTPS-only (TLS 1.2 or later), redirects included.
- `/etc/os-release` is parsed, not sourced.
- `set -Eeuo pipefail`, with an error trap that names the failing line.
- Only clashing packages that are actually installed are removed. Docker's full
  documented list (adds `docker-doc`, `docker-compose`, `podman-docker`) is checked.

### Added

- `--dry-run`, `--yes`, `--skip-upgrade`, `--skip-hello-world`,
  `--casaos-sha256`, `--casaos-script`, `--log`, `--no-log`, `--help`, `--version`.
- Log file at `/var/log/casaos-installer.log` (mode 0640).
- Checks for architecture and systemd, plus a warning when port 80 is in use.
- Safe re-runs: an existing CasaOS is not reinstalled.
- The summary prints CasaOS's real port from `/etc/casaos/gateway.ini`.
- Bats test suite (36 tests) and a CI workflow: ShellCheck, the tests on
  Debian 13, and a root dry run in a `debian:trixie` container.
- Dependabot for GitHub Actions, plus SECURITY.md, CONTRIBUTING.md, .editorconfig.

### Fixed

- `apt` replaced by `apt-get`, run non-interactively with a lock timeout and
  `--force-confold`, so an upgrade never stops at a config-file prompt.
- `hello-world` runs with `--rm` and its image is removed afterwards.
- Colours are turned off when output is not a terminal, or when `NO_COLOR` is set.

## [1.0.0] - 2026-10-13

- First packaged release: installer, README, MIT license, ShellCheck CI and a
  Debian 13 guard.
