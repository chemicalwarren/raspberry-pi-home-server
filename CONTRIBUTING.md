# Contributing

Thanks for helping improve this repository. The useful changes are the ones
another person can run on a Raspberry Pi, or read while standing at that Pi.

## Ground rules

- Keep secrets out of the tree. Tokens, passwords, real tailnet names, and
  live Homebridge configs do not belong in commits, issues, or pull requests.
  Use placeholders such as `REPLACE_WITH_RING_REFRESH_TOKEN`.
- Keep personal data out of the tree. No real names, email addresses,
  locations, or public IP addresses. Example addresses stay in
  `192.168.1.0/24`. The hostname in examples is `raspberrypi`. The tailnet
  name in examples is `example-tailnet`.
- The copyright line stays "the repository author".
- Scripts default to a safe action. A command that deletes archives,
  upgrades packages, restores configs, or installs files requires an
  explicit flag such as `--prune` or `--apply`.

## Before you open a pull request

Install the tools listed in the CI workflow, then run:

```bash
make lint
make test
```

`make lint` runs shellcheck, an shfmt diff, JSON parsing, and markdownlint.
`make test` runs the bats suite. Both have to pass.

Shell scripts use `shfmt -i 2 -ci -bn`. Format them with `make fmt`.

## Script conventions

- `#!/usr/bin/env bash` and `set -euo pipefail`.
- `--help` and `--version`. `--help` exits 0. A usage error exits 2.
- A failed check or a failed command exits 1.
- Resolve commands from `PATH`. Do not hard-code `/usr/bin`.
- Shared helpers live in `scripts/lib/common.sh` and are sourced from the
  real path of the caller, so the installed symlinks keep working.
- New behavior needs a bats test that does not touch the machine running
  the test. Mock `apt-get`, `systemctl`, and `sudo` by putting executables
  earlier on `PATH`.

## Documentation

Update the page under `docs/` that owns the behavior, and add a line to
[CHANGELOG.md](CHANGELOG.md) under the unreleased or current version.
Install guides should say how to verify the step, not only which command
to run.

## Commit messages

Write the subject in the imperative, as in "Add a weekly backup timer".
One commit should do one thing a reviewer can read on its own.

## Reports

Bugs and feature requests go through the issue forms. Security reports go
through the process in [SECURITY.md](SECURITY.md). Do not attach a
Teleporter zip or a `config.json` to either one.
