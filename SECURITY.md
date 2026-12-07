# Security policy

## Supported versions

Only the latest release on `main` gets fixes.

## Reporting a vulnerability

Please report privately through
[GitHub security advisories](https://github.com/mylesagnew/casaos-installation-deb13/security/advisories/new),
not a public issue. Include the script version (`--version`), what you ran,
and what happened. You should get a reply within a week.

## In scope

This repository's installer script: how it fetches, verifies and runs things
as root (key and hash checks, option parsing, file handling, logging).

## Out of scope

Report these upstream instead:

- CasaOS itself, including the `get.casaos.io` installer:
  [IceWhaleTech/CasaOS](https://github.com/IceWhaleTech/CasaOS)
- Docker Engine and its packages: [docker/docs](https://github.com/docker/docs/issues)
  or Docker's security contact
- Debian packages: [Debian security](https://www.debian.org/security/)

The README's threat model lists what the script defends against and what it
deliberately leaves to the operator.
