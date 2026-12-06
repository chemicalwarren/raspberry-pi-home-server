# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project follows [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## 1.0.0 - 2026-12-06

### Added

- Architecture, install, security, troubleshooting, and update/rollback
  documentation for a Raspberry Pi 5 running Pi-hole, Homebridge, and
  Tailscale on Debian 13.
- A read-only health check with colored text, JSON output, thresholds,
  throttle-flag decoding, and a hard failure when the `homebridge` apt
  package is installed without a hold.
- Backup, restore, and update scripts. Backup deletion, package
  installation, and restore writes stay behind explicit flags. The update
  script refuses to upgrade `homebridge` unless that upgrade is requested
  by name.
- An idempotent bootstrap script and example systemd timers for a weekly
  backup and a weekly health check.
- GitHub Actions lint and test workflow, bats coverage, and community
  health files.
