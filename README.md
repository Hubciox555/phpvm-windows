# phpvm for Windows

**Install, switch and configure PHP versions on Windows with one command** – like `nvm`, but for PHP.

```text
> phpvm install 8.4        # download the newest 8.4.x from windows.php.net, configure php.ini
> phpvm 8.4                # switch – works instantly in every open terminal
> php -v
PHP 8.4.28 (cli) (built: ...) (NTS Visual C++ 2022 x64)
> phpvm config             # change memory limits & extensions with an interactive checklist
```

- **No admin rights, no installer.** Plain PowerShell, works on Windows 10/11 out of the box (PowerShell 5.1+).
- **Switching is instant and global**: one directory junction, `php` is the selected version in cmd, PowerShell, Git Bash, Composer, WP-CLI, Laravel, PhpStorm…
- **Downloads official builds** from [downloads.php.net/~windows](https://downloads.php.net/~windows/releases/) (current and archived versions) and verifies SHA256 checksums when published.
- **Asks NTS or TS** – with a short explanation and a recommendation.
- **Creates a ready-to-use `php.ini`** (sensible development defaults, the usual extensions enabled, absolute `extension_dir`).
- **`phpvm config`** – step-by-step wizard for the most important settings + extension checklist (arrow keys, space, enter).
- **Separate CLI config**: `php-cli.ini` = your `php.ini` with `memory_limit = -1`, so Composer and artisan never run out of memory while the web server keeps a sane limit.

---

## Installation

Open **PowerShell** and run:

```powershell
irm https://raw.githubusercontent.com/Hubciox555/phpvm-windows/main/install.ps1 | iex
```

Then open a **new** terminal:

```powershell
phpvm available        # what can be installed
phpvm install 8.4      # install the newest 8.4.x
```

What the installer does: copies phpvm to `%LOCALAPPDATA%\phpvm`, unblocks the files, **asks where your PHP versions live** and adds two entries to your **user** PATH (`phpvm` itself and `<versions folder>\current`). Nothing else.

### Already using MAMP, Laragon or WampServer?

During setup phpvm looks for their PHP folders and offers them next to its own default:

```text
Where are (or will be) your PHP versions stored?

  >  C:\Users\you\AppData\Local\phpvm\versions   (phpvm default)
      empty / new folder

     C:\MAMP\bin\php   (MAMP / MAMP PRO)
      14 PHP version(s) found
      MAMP / MAMP PRO: websites keep using that app's own PHP settings;
      phpvm switches PHP for the command line and IDEs.

     Other folder...
```

Pick the app folder and `phpvm 8.3` immediately switches your terminal to the PHP 8.3 that MAMP already has – nothing is downloaded twice. Folder names like `php8.3.1` (MAMP, WampServer) and `php-8.3.1-Win32-vs16-x64` (Laragon) are recognised. New versions from `phpvm install` go into the same folder.

Change it any time with `phpvm root` (or `phpvm root D:\php`).

<details>
<summary>Custom folders</summary>

```powershell
$env:PHPVM_INSTALL_DIR = 'C:\tools\phpvm'   # where phpvm goes
$env:PHPVM_ROOT        = 'C:\php'           # where PHP versions go
irm https://raw.githubusercontent.com/Hubciox555/phpvm-windows/main/install.ps1 | iex
```
</details>

<details>
<summary>Scoop</summary>

```powershell
scoop bucket add phpvm https://github.com/Hubciox555/phpvm-windows
scoop install phpvm/phpvm
```
</details>

<details>
<summary>Manual</summary>

1. Download `phpvm.zip` from [Releases](https://github.com/Hubciox555/phpvm-windows/releases) and unzip it anywhere (e.g. `C:\tools\phpvm`).
2. Right-click the files → Properties → *Unblock* (or `Get-ChildItem C:\tools\phpvm | Unblock-File`).
3. Run `C:\tools\phpvm\phpvm.cmd setup` and open a new terminal.
</details>

**Requirement for PHP itself:** the [Microsoft Visual C++ Redistributable (x64)](https://aka.ms/vc14/vc_redist.x64.exe). Most PCs already have it – phpvm tells you if PHP does not start because it is missing.

---

## Commands

| Command | What it does |
|---|---|
| `phpvm <version>` / `phpvm use <version>` | Switch: `phpvm 8.2` (newest installed 8.2.x), `phpvm 8.2.12`, `phpvm 8` or a folder name |
| `phpvm list` | Installed versions (`*` = active) |
| `phpvm current` | Active version |
| `phpvm available [8.4]` | Versions on downloads.php.net (newest per branch, or all of a branch) |
| `phpvm install <version> [nts\|ts] [x86] [force]` | Download, unpack, create `php.ini` + `php-cli.ini`, run the config wizard |
| `phpvm uninstall <version>` | Delete an installed version |
| `phpvm config [version]` | Wizard: settings + extension checklist (active version by default) |
| `phpvm sync-cli [version\|all]` | Re-create `php-cli.ini` from `php.ini` |
| `phpvm setup` | Choose the versions folder, PATH setup, conflict check (run by the installer) |
| `phpvm root [path]` | Show / change the versions folder (e.g. `C:\MAMP\bin\php`) |
| `phpvm doctor` | Finds other `php.exe` / `php.bat` that shadow phpvm in PATH, `PHPRC` overrides |
| `phpvm version` · `phpvm self-update` · `phpvm self-uninstall` | phpvm itself |

`--yes` (or `PHPVM_NONINTERACTIVE=1`) accepts every default without asking – handy for scripts and CI.

---

## How it works

```
%LOCALAPPDATA%\phpvm\versions\
├── php-7.4.33-nts\
├── php-8.3.29-nts\
├── php-8.4.28-nts\
└── current  ──►  php-8.4.28-nts     (directory junction, in your PATH)
```

`phpvm 8.3` only re-points the `current` junction. No PATH edits, no admin rights, no new terminal needed. Every tool that calls `php` – or that you point at `...\versions\current\php.exe` (PhpStorm, VS Code) – follows the switch.

### php.ini and php-cli.ini

Every version has its own `php.ini` (web server / FastCGI) and `php-cli.ini`. PHP's command line reads `php-cli.ini` **instead of** `php.ini`, so phpvm generates it as an exact copy with one change: `memory_limit = -1`. After editing `php.ini` by hand, run `phpvm sync-cli` (the `config` wizard does it for you).

### NTS or TS?

| | NTS – Non Thread Safe **(recommended)** | TS – Thread Safe |
|---|---|---|
| Use it for | CLI (php, Composer, WP-CLI, artisan, PHPUnit), PhpStorm, php-cgi / FastCGI (nginx, IIS, Apache + mod_fcgid, MAMP PRO) | Apache loading PHP **as a module** (`LoadModule php_module …\php8apache2_4.dll`) |
| Speed | slightly faster (no thread locking) | – |

Both behave the same on the command line. Extra DLL extensions (Xdebug, imagick, redis…) must be downloaded for the same type.

---

## Configuration

### php.ini defaults

`phpvm install` creates `php.ini` from PHP's `php.ini-development` and applies:

| Setting | Value |
|---|---|
| `memory_limit` | `512M` (CLI: `-1`) |
| `max_execution_time` / `max_input_time` | `300` / `60` |
| `max_input_vars` | `5000` |
| `post_max_size` / `upload_max_filesize` | `256M` |
| `realpath_cache_ttl` | `600` |
| OPcache | `memory_consumption=256`, `interned_strings_buffer=16`, `max_accelerated_files=20000`, `revalidate_freq=0` |
| `date.timezone` | `UTC` |
| Extensions | curl, fileinfo, gd, intl, mbstring, exif, mysqli, openssl, pdo_mysql, pdo_sqlite, sqlite3, soap, sodium, zip, opcache (only if the DLL exists in that build) |

### settings.json

Copy `settings.example.json` to `settings.json` next to `phpvm.cmd` to change the defaults for new installs:

```json
{
  "root": "D:\\php",
  "ini": {
    "date.timezone": "Europe/Warsaw",
    "smtp_port": "1025",
    "sendmail_from": "dev@localhost.test",
    "memory_limit": null
  },
  "extensions": ["curl", "mbstring", "intl", "pdo_mysql", "openssl", "zip"]
}
```

- `root` – folder for PHP versions. The `PHPVM_ROOT` environment variable wins – it is what `phpvm setup` / `phpvm root` set.
- `ini` – added on top of the defaults; `null` removes a default.
- `extensions` – replaces the default extension list.

`self-update` never touches `settings.json`.

---

## Tips

- **PhpStorm / VS Code:** set the PHP interpreter to `%LOCALAPPDATA%\phpvm\versions\current\php.exe` once – it follows `phpvm`.
- **Catch e-mails locally:** run [Mailpit](https://mailpit.axllent.org/) and set `smtp_port = 1025` (`phpvm config`). On Windows `mail()` also needs `sendmail_from` when the script sets no `From:` header.
- **Existing PHP in PATH** (XAMPP, an old `php.bat`…): `phpvm doctor` shows what shadows phpvm.

## Troubleshooting

| Problem | Fix |
|---|---|
| `php` is still the old version | `where php` – the first entry wins. Run `phpvm doctor`, remove the older entry from PATH or rename the `php.bat`. Note that the **system** PATH comes before the user PATH. |
| PHP does not start, `VCRUNTIME140.dll` / exit code `-1073741515` | Install the [Visual C++ Redistributable x64](https://aka.ms/vc14/vc_redist.x64.exe). PHP 8.4+ needs a 2022 (or newer) build of it. |
| `Unable to load dynamic library …` | The extension DLL is missing in that build or was built for the other NTS/TS type – uncheck it in `phpvm config`. |
| Antivirus blocks the download | Allow `downloads.php.net`, or download the zip manually and unpack it into the versions folder (`php-8.4.28-nts`), then `phpvm config 8.4`. |

## Uninstall

```powershell
phpvm self-uninstall
```

Removes the PATH entries and the `current` link, and asks whether to delete the installed PHP versions and the phpvm folder.

## Development

```powershell
Install-Module Pester -MinimumVersion 5.5 -Scope CurrentUser
Invoke-Pester ./tests
```

CI runs the tests on Windows PowerShell 5.1 and PowerShell 7 and does a real `phpvm install 8.4` on a Windows runner. Releases: bump `$PhpvmVersion` in `phpvm-core.ps1`, update `CHANGELOG.md`, push a tag `vX.Y.Z` – GitHub Actions builds `phpvm.zip`, creates the release and updates the Scoop manifest.

## License

[MIT](LICENSE)
