# Contributing

Thanks for helping. This is a small, single-purpose script, so the bar is
**simple, readable, and safe to run as root**.

## Ground rules

- Keep it one dependency-free Bash script that targets Debian 13 only.
- Every command that changes the system goes through `run_cmd` or `apt_get`,
  so `--dry-run` stays honest.
- Download only over HTTPS, and verify what you download (a fingerprint or a hash)
  before it runs or is trusted.
- Never `source` or `eval` anything that came from outside the script.
- New behaviour needs a Bats test. New flags need a line in `--help` and the README.

## Before you open a pull request

```bash
shellcheck -x install_casaos_debian13.sh tests/install.bats   # must be clean
bats tests/                                                     # must pass
bash install_casaos_debian13.sh --dry-run                       # sanity check
```

Install the tools with `apt-get install shellcheck bats` (Debian/Ubuntu) or
`brew install shellcheck bats-core` (macOS). The tests stub every command that
would change the system, so they are safe on your workstation.

If you can, also do one real install on a throwaway Debian 13 VM and say so in
the PR. CI cannot, because it has no systemd.

## Changing the pinned Docker key

Only if Docker rotates its key. Link Docker's announcement in the PR, update
`DOCKER_KEY_FPR` and `tests/fixtures/docker.asc` together, and note it in
`CHANGELOG.md`.

## Commits

Small, focused commits with a clear message. Add your change under
`[Unreleased]` in `CHANGELOG.md`.
