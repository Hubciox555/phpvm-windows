# Changelog

All notable changes to this project are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/) and the project uses [Semantic Versioning](https://semver.org/).

## [1.1.0] - 2026-12-05

### Added
- `phpvm setup` (and the installer) asks where PHP versions are stored and offers existing PHP folders of MAMP / MAMP PRO, Laragon and WampServer, so their versions can be switched from the command line without downloading them again.
- `phpvm root` / `phpvm root <path>` - show or change the versions folder later (moves the PATH entry and the `current` link).

### Fixed
- Turning an extension off failed when phpvm was dot-sourced from another scope (e.g. Pester tests).

### Changed
- GitHub Actions use `actions/checkout@v5` (Node.js 24).

## [1.0.0] - 2026-12-05

### Added
- Switch PHP versions with a directory junction (`phpvm <version>`), version prefixes (`8`, `8.4`, `8.4.28`).
- `phpvm install` – downloads official builds from downloads.php.net (current + archives), SHA256 check, NTS/TS choice with explanation, x86 option.
- `phpvm available` – list versions available for download.
- `phpvm config` – wizard for the most important php.ini settings and an extension checklist.
- `php-cli.ini` generated from `php.ini` with `memory_limit = -1` (`phpvm sync-cli`).
- `phpvm uninstall`, `phpvm doctor`, `phpvm self-update`, `phpvm self-uninstall`.
- `settings.json` for custom defaults; non-interactive mode (`--yes`, `PHPVM_NONINTERACTIVE=1`).
- One-line installer, Scoop manifest, CI on Windows PowerShell 5.1 and PowerShell 7.

[1.1.0]: https://github.com/Hubciox555/phpvm-windows/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/Hubciox555/phpvm-windows/releases/tag/v1.0.0
