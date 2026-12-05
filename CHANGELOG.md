# Changelog

All notable changes to this project are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/) and the project uses [Semantic Versioning](https://semver.org/).

## [1.0.0] - 2026-12-05

### Added
- Switch PHP versions with a directory junction (`phpvm <version>`), version prefixes (`8`, `8.4`, `8.4.28`).
- `phpvm install` – downloads official builds from downloads.php.net (current + archives), SHA256 check, NTS/TS choice with explanation, x86 option.
- `phpvm available` – list versions available for download.
- `phpvm config` – wizard for the most important php.ini settings and an extension checklist.
- `php-cli.ini` generated from `php.ini` with `memory_limit = -1` (`phpvm sync-cli`).
- `phpvm setup` asks for the versions folder and offers existing MAMP / Laragon / WampServer PHP folders; `phpvm root` changes it later.
- `phpvm uninstall`, `phpvm doctor`, `phpvm self-update`, `phpvm self-uninstall`.
- `settings.json` for custom defaults; non-interactive mode (`--yes`, `PHPVM_NONINTERACTIVE=1`).
- One-line installer, Scoop manifest, CI on Windows PowerShell 5.1 and PowerShell 7.
