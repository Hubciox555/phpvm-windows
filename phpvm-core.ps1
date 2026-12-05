<#
  phpvm - PHP version manager for Windows (nvm-style)
  https://github.com/Hubciox555/phpvm-windows

  How it works:
    <root>\current  is a directory junction pointing to the selected version.
    <root>\current  is in PATH once, so "php" always means the selected version.
    Switching = re-pointing the junction (no admin, no PATH edits, works in all
    open terminals immediately).

  Run "phpvm help" for the list of commands.

  Versions root: env PHPVM_ROOT, else "root" in settings.json,
  else %LOCALAPPDATA%\phpvm\versions.
#>

# No param() block on purpose: arguments like "--nts" or "-h" must reach the
# script as plain strings instead of being parsed as PowerShell parameters.
$Command = if ($args.Count -gt 0) { "$($args[0])" } else { '' }
$Arg     = if ($args.Count -gt 1) { "$($args[1])" } else { '' }
$Rest    = @()
if ($args.Count -gt 2) { $Rest = @($args[2..($args.Count - 1)] | ForEach-Object { "$_" }) }

# Non-interactive mode: accept every default (CI, scripts).  PHPVM_NONINTERACTIVE=1  or  --yes / -y
$AssumeDefaults = ($env:PHPVM_NONINTERACTIVE -eq '1') -or ($Rest -contains '--yes') -or ($Rest -contains '-y') -or
                  ($Arg -eq '--yes') -or ($Arg -eq '-y')
if ($Arg -eq '--yes' -or $Arg -eq '-y') { $Arg = '' }

$ErrorActionPreference = 'Stop'

$PhpvmVersion = '1.1.0'
$RepoSlug     = 'Hubciox555/phpvm-windows'

$ScriptDir    = $PSScriptRoot.TrimEnd('\')
$SettingsFile = Join-Path $ScriptDir 'settings.json'

# optional user settings (see settings.example.json)
$UserSettings = $null
if (Test-Path -LiteralPath $SettingsFile) {
    try {
        $raw = Get-Content -LiteralPath $SettingsFile -Raw
        if ($raw -and $raw.Trim()) { $UserSettings = $raw | ConvertFrom-Json }
    }
    catch { Write-Host "phpvm: settings.json is not valid JSON - ignored ($($_.Exception.Message))" -ForegroundColor Yellow }
}

$PhpRoot = if ($env:PHPVM_ROOT) { $env:PHPVM_ROOT }
           elseif ($UserSettings -and $UserSettings.root) { [Environment]::ExpandEnvironmentVariables($UserSettings.root) }
           elseif ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'phpvm\versions' }
           else { Join-Path $ScriptDir 'versions' }
$PhpRoot = $PhpRoot.TrimEnd('\', '/')
$Current = Join-Path $PhpRoot 'current'

# Folders of other PHP stacks that keep one sub-folder per version (offered by "phpvm setup")
$KnownPhpFolders = @(
    @{ Path = 'C:\MAMP\bin\php';    Name = 'MAMP / MAMP PRO' }
    @{ Path = 'C:\laragon\bin\php'; Name = 'Laragon' }
    @{ Path = 'D:\laragon\bin\php'; Name = 'Laragon' }
    @{ Path = 'C:\wamp64\bin\php';  Name = 'WampServer' }
    @{ Path = 'C:\wamp\bin\php';    Name = 'WampServer' }
)

$ReleaseDirs = @(
    'https://downloads.php.net/~windows/releases/',
    'https://downloads.php.net/~windows/releases/archives/'
)

# Defaults written to every php.ini created by "phpvm install" (development-friendly).
# Override / extend them with "ini" in settings.json (a value of null removes a default).
$IniSettings = [ordered]@{
    'memory_limit'                    = '512M'
    'max_execution_time'              = '300'
    'max_input_time'                  = '60'
    'max_input_vars'                  = '5000'
    'post_max_size'                   = '256M'
    'upload_max_filesize'             = '256M'
    'realpath_cache_ttl'              = '600'
    'opcache.memory_consumption'      = '256'
    'opcache.interned_strings_buffer' = '16'
    'opcache.max_accelerated_files'   = '20000'
    'opcache.revalidate_freq'         = '0'
    'date.timezone'                   = 'UTC'
}
# Extensions enabled by "phpvm install" (only if the .dll exists in that build).
# Replace the list with "extensions" in settings.json.
$IniExtensions = @('curl', 'fileinfo', 'gd', 'intl', 'mbstring', 'exif', 'mysqli', 'openssl',
                   'pdo_mysql', 'pdo_sqlite', 'sqlite3', 'soap', 'sodium', 'zip')

if ($UserSettings) {
    if ($UserSettings.ini) {
        foreach ($p in $UserSettings.ini.PSObject.Properties) {
            if ($null -eq $p.Value) { $IniSettings.Remove($p.Name) } else { $IniSettings[$p.Name] = "$($p.Value)" }
        }
    }
    if ($null -ne $UserSettings.extensions) { $IniExtensions = @($UserSettings.extensions | ForEach-Object { "$_" }) }
}

# Settings shown by "phpvm config" (step 1)
$ConfigSettings = @(
    @{ Key = 'memory_limit';               Desc = 'Max memory per web request (CLI uses php-cli.ini: -1 = no limit)' }
    @{ Key = 'max_execution_time';         Desc = 'Max seconds per web request (CLI: always unlimited)' }
    @{ Key = 'max_input_time';             Desc = 'Max seconds to receive POST data / uploads' }
    @{ Key = 'max_input_vars';             Desc = 'Max number of form fields (big WP menus, WooCommerce variations)' }
    @{ Key = 'post_max_size';              Desc = 'Max POST body size (must be >= upload_max_filesize)' }
    @{ Key = 'upload_max_filesize';        Desc = 'Max size of one uploaded file' }
    @{ Key = 'display_errors';             Desc = 'Show errors in the output: On (dev) / Off (production)' }
    @{ Key = 'error_reporting';            Desc = 'Which errors are reported, e.g. E_ALL  or  E_ALL & ~E_DEPRECATED' }
    @{ Key = 'date.timezone';              Desc = 'Default time zone, e.g. Europe/Warsaw, America/New_York (empty = UTC)' }
    @{ Key = 'opcache.revalidate_freq';    Desc = 'OPcache: seconds between file change checks (0 = every request)' }
    @{ Key = 'opcache.memory_consumption'; Desc = 'OPcache: memory in MB for compiled code' }
    @{ Key = 'smtp_port';                  Desc = 'mail(): SMTP port (25 default, 1025 = Mailpit / MailHog)' }
    @{ Key = 'sendmail_from';              Desc = 'mail(): sender used when a script sets no From: header' }
)

# Short descriptions for the extension list (step 2)
$ExtInfo = @{
    'apcu' = 'in-memory user cache'; 'bz2' = 'bzip2 compression'; 'com_dotnet' = 'COM / .NET (Windows only)'
    'curl' = 'HTTP client - APIs, WP updates (needed by most apps)'; 'dba' = 'Berkeley-style key/value databases'
    'enchant' = 'spell checking'; 'exif' = 'photo metadata (load after mbstring)'; 'ffi' = 'call C libraries from PHP'
    'fileinfo' = 'MIME type detection for uploads'; 'ftp' = 'FTP client'; 'gd' = 'image processing (thumbnails)'
    'gd2' = 'image processing (thumbnails)'; 'gettext' = 'translations (.mo files)'; 'gmp' = 'big integer math (web-push, crypto)'
    'imagick' = 'ImageMagick image processing'; 'imap' = 'IMAP/POP3 mailboxes'; 'intl' = 'i18n: numbers, dates, collation (WooCommerce, Laravel)'
    'ldap' = 'LDAP / Active Directory'; 'mbstring' = 'multibyte (UTF-8) strings - needed by most frameworks'
    'memcache' = 'Memcached client'; 'mysqli' = 'MySQL / MariaDB (WordPress)'; 'oci8_12c' = 'Oracle DB'; 'oci8_19' = 'Oracle DB'
    'odbc' = 'ODBC databases'; 'opcache' = 'bytecode cache - much faster PHP'; 'openssl' = 'TLS / encryption (required by Composer)'
    'pdo_firebird' = 'Firebird via PDO'; 'pdo_mysql' = 'MySQL via PDO (Laravel, Symfony, PrestaShop)'; 'pdo_oci' = 'Oracle via PDO'
    'pdo_odbc' = 'ODBC via PDO'; 'pdo_pgsql' = 'PostgreSQL via PDO'; 'pdo_sqlite' = 'SQLite via PDO (tests)'
    'pgsql' = 'PostgreSQL'; 'redis' = 'Redis client'; 'shmop' = 'shared memory'; 'snmp' = 'SNMP'
    'soap' = 'SOAP APIs (GUS/REGON, VIES, couriers)'; 'sockets' = 'low-level sockets (queues, websockets)'
    'sodium' = 'modern cryptography (libsodium)'; 'sqlite3' = 'SQLite'; 'sysvshm' = 'System V shared memory'
    'tidy' = 'HTML cleanup / repair'; 'xdebug' = 'debugger + coverage (slows PHP down)'; 'xmlrpc' = 'XML-RPC'
    'xsl' = 'XSLT transformations'; 'zip' = 'ZIP archives (Composer, imports)'
}
$ZendExtensions = @('opcache', 'xdebug')

# ---------------------------------------------------------------- helpers

function Get-PhpVersionFromExe([string]$exe) {
    try {
        $out = & $exe -n -r 'echo PHP_VERSION;' 2>$null
        if ("$out" -match '^(\d+\.\d+\.\d+)') { return $Matches[1] }
    } catch {}
    return $null
}

function Get-Versions([string]$root = $PhpRoot) {
    if (-not $root -or -not (Test-Path -LiteralPath $root)) { return @() }
    $list = foreach ($d in Get-ChildItem -LiteralPath $root -Directory -Force) {
        if ($d.Name -ieq 'current') { continue }
        if ($d.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        $exe = Join-Path $d.FullName 'php.exe'
        if (-not (Test-Path -LiteralPath $exe)) { continue }

        # Full x.y.z in folder name -> use it (fast). Otherwise ask php.exe.
        $ver = $null
        if ($d.Name -match '(\d+\.\d+\.\d+)') { $ver = $Matches[1] }
        if (-not $ver) { $ver = Get-PhpVersionFromExe $exe }
        if (-not $ver -and $d.Name -match '(\d+\.\d+)') { $ver = $Matches[1] }
        if (-not $ver) { $ver = '0.0' }

        [pscustomobject]@{ Name = $d.Name; Path = $d.FullName.TrimEnd('\'); Version = $ver; Sort = [version]$ver }
    }
    $list | Sort-Object Sort, Name -Descending
}

function Get-CurrentTarget {
    $item = Get-Item -LiteralPath $Current -Force -ErrorAction SilentlyContinue
    if (-not $item -or -not $item.LinkType) { return $null }
    $t = @($item.Target)[0]
    if (-not $t) { return $null }
    return ($t -replace '^\\\\\?\\', '' -replace '^\\\?\?\\', '').TrimEnd('\')
}

function Resolve-Version([string]$q) {
    $q = $q.Trim().TrimStart('v', 'V')
    $all = @(Get-Versions)
    # 1) exact folder name
    $hit = $all | Where-Object { $_.Name -ieq $q } | Select-Object -First 1
    if ($hit) { return $hit }
    # 2) version prefix, highest wins (8 -> newest 8.x, 8.2 -> newest 8.2.x)
    $all | Where-Object { $_.Version -eq $q -or $_.Version.StartsWith("$q.") } | Select-Object -First 1
}

function Get-RegistryPath([string]$scope) {
    if ($scope -eq 'User') {
        $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment')
    } else {
        $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SYSTEM\CurrentControlSet\Control\Session Manager\Environment')
    }
    if (-not $key) { return '' }
    $v = $key.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    $key.Close()
    return "$v"
}

function Read-YesNo([string]$question, [bool]$default = $true) {
    if ($AssumeDefaults) { Write-Host "$question $(if ($default) { 'Yes' } else { 'No' }) (default)"; return $default }
    $interactive = $true
    try { if ([Console]::IsInputRedirected) { $interactive = $false } } catch { $interactive = $false }
    if (-not $interactive) {
        # no real console (piped input) -> classic Y/n prompt
        $hint = if ($default) { '[Y/n]' } else { '[y/N]' }
        $a = Read-Host "$question $hint"
        if (-not $a) { return $default }
        return ($a -match '^(y|t|yes|tak)$')
    }

    # arrow-key selector:  Question   [ Yes ]   No
    $sel = $default
    Write-Host $question -NoNewline
    if ([Console]::CursorLeft + 40 -gt [Console]::WindowWidth) { Write-Host ''; Write-Host '   ' -NoNewline }
    else { Write-Host '   ' -NoNewline }
    $left = [Console]::CursorLeft
    $top  = [Console]::CursorTop
    $done = $false
    while ($true) {
        [Console]::SetCursorPosition($left, $top)
        if ($done) {
            if ($sel) { Write-Host ' Yes ' -ForegroundColor Green -NoNewline } else { Write-Host ' No ' -ForegroundColor Red -NoNewline }
            Write-Host (' ' * 34)          # wipe the rest of the line, then newline
            return $sel
        }
        if ($sel) { Write-Host ' Yes ' -ForegroundColor Black -BackgroundColor Green -NoNewline } else { Write-Host ' Yes ' -NoNewline }
        Write-Host '  ' -NoNewline
        if (-not $sel) { Write-Host ' No ' -ForegroundColor Black -BackgroundColor Red -NoNewline } else { Write-Host ' No ' -NoNewline }
        Write-Host '   arrows + Enter' -ForegroundColor DarkGray -NoNewline

        $k = ([Console]::ReadKey($true)).Key.ToString()
        switch ($k) {
            { $_ -in 'LeftArrow', 'RightArrow', 'UpArrow', 'DownArrow', 'Tab' } { $sel = -not $sel }
            { $_ -in 'Y', 'T' } { $sel = $true;  $done = $true }
            'N'                 { $sel = $false; $done = $true }
            'Enter'             { $done = $true }
            'Escape'            { $sel = $false; $done = $true }
        }
    }
}

# ---------------------------------------------------------------- remote (downloads.php.net)

function Get-WebText([string]$url) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $wc = New-Object System.Net.WebClient
    $wc.Headers['User-Agent'] = 'phpvm'
    try { return $wc.DownloadString($url) } finally { $wc.Dispose() }
}

function Get-RemoteBuilds {
    # matches php-8.5.13-nts-Win32-vs17-x64.zip / php-7.4.33-Win32-vc15-x86.zip
    # (debug-pack / devel-pack / test-pack / src are not matched)
    $rx   = [regex]'php-(\d+\.\d+\.\d+)(-nts)?-Win32-((?:vc|VC|vs)\d+)-(x64|x86)\.zip'
    $seen = @{}
    $list = New-Object System.Collections.Generic.List[object]
    foreach ($dir in $ReleaseDirs) {
        try { $html = Get-WebText $dir }
        catch { Write-Host "  ! cannot read $dir ($($_.Exception.Message))" -ForegroundColor Yellow; continue }
        foreach ($m in $rx.Matches($html)) {
            if ($seen.ContainsKey($m.Value)) { continue }
            $seen[$m.Value] = $true
            $list.Add([pscustomobject]@{
                Version = $m.Groups[1].Value
                Sort    = [version]$m.Groups[1].Value
                Nts     = [bool]$m.Groups[2].Success
                Vc      = $m.Groups[3].Value
                Arch    = $m.Groups[4].Value
                File    = $m.Value
                Url     = $dir + $m.Value
                Dir     = $dir
            })
        }
    }
    if ($list.Count -eq 0) { throw 'Could not read the PHP release list from downloads.php.net' }
    $list | Sort-Object Sort -Descending
}

function Test-VersionMatch([string]$version, [string]$q) {
    return ($version -eq $q -or $version.StartsWith("$q."))
}

# ---------------------------------------------------------------- php.ini generation

function Set-IniValue([ref]$text, [string]$key, [string]$value) {
    $k = [regex]::Escape($key)
    $line = "$key = $value"
    $active = [regex]"(?m)^[ \t]*$k[ \t]*=[^\r\n]*"
    if ($active.IsMatch($text.Value)) { $text.Value = $active.Replace($text.Value, $line.Replace('$', '$$')); return }
    $commented = [regex]"(?m)^[ \t]*;[ \t]*$k[ \t]*=[^\r\n]*"
    if ($commented.IsMatch($text.Value)) { $text.Value = $commented.Replace($text.Value, $line.Replace('$', '$$'), 1); return }
    $text.Value = $text.Value.TrimEnd() + "`r`n$line`r`n"
}

function Enable-IniExtension([ref]$text, [string]$extDir, [string]$name, [switch]$Zend) {
    if (-not (Test-Path -LiteralPath (Join-Path $extDir "php_$name.dll"))) { return $false }
    $kw = if ($Zend) { 'zend_extension' } else { 'extension' }
    $n  = [regex]::Escape($name)
    $body = "$kw[ \t]*=[ \t]*`"?(?:php_)?$n(?:\.dll)?`"?(?=[ \t;\r\n]|$)"
    if ([regex]::IsMatch($text.Value, "(?mi)^[ \t]*$body")) { return $true }        # already on
    $commented = [regex]"(?mi)^;($body)"                                              # real template lines: ;extension=curl
    if ($commented.IsMatch($text.Value)) { $text.Value = $commented.Replace($text.Value, '$1', 1); return $true }
    $text.Value = $text.Value.TrimEnd() + "`r`n$kw=php_$name.dll`r`n"
    return $true
}

function New-PhpIni([string]$dir) {
    $ini = Join-Path $dir 'php.ini'
    if (Test-Path -LiteralPath $ini) { Write-Host '  php.ini already exists - left unchanged' -ForegroundColor Yellow; return }
    $tpl = Join-Path $dir 'php.ini-development'
    if (-not (Test-Path -LiteralPath $tpl)) { $tpl = Join-Path $dir 'php.ini-production' }
    if (-not (Test-Path -LiteralPath $tpl)) { throw "No php.ini-development / php.ini-production in $dir" }

    $enc    = [Text.Encoding]::GetEncoding(28591)
    $t      = [IO.File]::ReadAllText($tpl, $enc)
    $extDir = Join-Path $dir 'ext'

    $extLine = 'extension_dir = "' + ($extDir -replace '\\', '/') + '"'
    $winRx = [regex]'(?m)^;[ \t]*extension_dir[ \t]*=[ \t]*"ext"[^\r\n]*'     # the "On windows:" line
    if (-not [regex]::IsMatch($t, '(?m)^[ \t]*extension_dir[ \t]*=') -and $winRx.IsMatch($t)) { $t = $winRx.Replace($t, $extLine.Replace('$', '$$'), 1) }
    else { Set-IniValue ([ref]$t) 'extension_dir' ('"' + ($extDir -replace '\\', '/') + '"') }

    $missing = @()
    foreach ($e in $IniExtensions) {
        $ok = $false
        if ($e -eq 'gd') { $ok = (Enable-IniExtension ([ref]$t) $extDir 'gd') -or (Enable-IniExtension ([ref]$t) $extDir 'gd2') }
        else             { $ok = Enable-IniExtension ([ref]$t) $extDir $e }
        if (-not $ok) { $missing += $e }
    }
    if (-not (Enable-IniExtension ([ref]$t) $extDir 'opcache' -Zend)) { $missing += 'opcache' }

    foreach ($k in $IniSettings.Keys) { Set-IniValue ([ref]$t) $k $IniSettings[$k] }

    [IO.File]::WriteAllText($ini, $t, $enc)
    Write-Host '  php.ini created with the phpvm defaults' -ForegroundColor Green
    if ($missing -contains 'opcache') {
        $missing = @($missing | Where-Object { $_ -ne 'opcache' })
        Write-Host '  opcache: no php_opcache.dll - built into PHP 8.5+ (always available)' -ForegroundColor DarkGray
    }
    if ($missing) { Write-Host "  not in this build (no .dll): $($missing -join ', ')" -ForegroundColor DarkGray }
}

# ---------------------------------------------------------------- phpvm config

function Get-ExtName([string]$value) {
    $v = $value.Trim().Trim('"', "'")
    $v = ($v -split '[\\/]')[-1]
    return (($v -replace '(?i)\.dll$', '') -replace '(?i)^php_', '').ToLower()
}

function Test-ZendExt([string]$name) {
    foreach ($z in $ZendExtensions) { if ($name -eq $z -or $name -like "$z-*") { return $true } }
    return $false
}

function Get-ActiveExtensions([string]$text) {
    $r = @{}
    foreach ($m in [regex]::Matches($text, '(?m)^[ \t]*(?:zend_)?extension[ \t]*=[ \t]*([^;\r\n]+)')) {
        $r[(Get-ExtName $m.Groups[1].Value)] = $true
    }
    return $r
}

function Disable-IniExtension([ref]$text, [string]$name) {
    # comment out every active (zend_)extension line that loads $name
    # (plain loop instead of a MatchEvaluator closure: closures lose access to the
    #  script's functions when phpvm is dot-sourced from another scope, e.g. Pester)
    $src  = $text.Value
    $rx   = [regex]'(?m)^[ \t]*(?:zend_)?extension[ \t]*=[ \t]*([^;\r\n]+)'
    $sb   = New-Object System.Text.StringBuilder
    $last = 0
    foreach ($m in $rx.Matches($src)) {
        if ((Get-ExtName $m.Groups[1].Value) -ne $name) { continue }
        [void]$sb.Append($src, $last, $m.Index - $last)
        [void]$sb.Append(';')
        $last = $m.Index
    }
    [void]$sb.Append($src, $last, $src.Length - $last)
    $text.Value = $sb.ToString()
}

function Get-IniValue([string]$text, [string]$key) {
    $k  = [regex]::Escape($key)
    $ms = [regex]::Matches($text, "(?m)^[ \t]*$k[ \t]*=[ \t]*([^\r\n]*)")
    if ($ms.Count -eq 0) { return $null }
    $v = $ms[$ms.Count - 1].Groups[1].Value          # the last one wins in php.ini
    return (($v -replace '\s;.*$', '').Trim().Trim('"'))
}

function Select-CheckboxesText([string]$title, [object[]]$items) {
    while ($true) {
        Write-Host ''
        Write-Host $title -ForegroundColor Cyan
        for ($i = 0; $i -lt $items.Count; $i++) {
            $it  = $items[$i]
            $box = if ($it.Checked) { '[x]' } else { '[ ]' }
            Write-Host ('  {0,3}. {1} {2,-22} {3}' -f ($i + 1), $box, $it.Name, $it.Note) -ForegroundColor $(if ($it.Checked) { 'Green' } else { 'Gray' })
        }
        $a = Read-Host 'Numbers to toggle (e.g. 3 7 12), Enter = accept'
        if (-not $a) { return $true }
        foreach ($n in ($a -split '[ ,;]+')) {
            if ($n -match '^\d+$' -and [int]$n -ge 1 -and [int]$n -le $items.Count) {
                $items[[int]$n - 1].Checked = -not $items[[int]$n - 1].Checked
            }
        }
    }
}

function Select-Checkboxes([string]$title, [object[]]$items) {
    $interactive = $true
    try { if ([Console]::IsInputRedirected -or [Console]::WindowHeight -lt 10) { $interactive = $false } } catch { $interactive = $false }
    if (-not $interactive) { return (Select-CheckboxesText $title $items) }

    $orig = @($items | ForEach-Object { $_.Checked })
    $pos = 0; $offset = 0
    Clear-Host
    while ($true) {
        $w = [Math]::Max(40, [Console]::WindowWidth - 1)
        $h = [Math]::Max(5, [Console]::WindowHeight - 6)
        if ($pos -lt $offset) { $offset = $pos }
        if ($pos -ge $offset + $h) { $offset = $pos - $h + 1 }
        $end = [Math]::Min($items.Count, $offset + $h)

        [Console]::SetCursorPosition(0, 0)
        Write-Host ($title.PadRight($w)).Substring(0, $w) -ForegroundColor Cyan
        Write-Host ('  Up/Down: move   Space: on/off   Enter: accept   Esc: cancel'.PadRight($w)).Substring(0, $w) -ForegroundColor DarkGray
        Write-Host (''.PadRight($w))
        for ($i = $offset; $i -lt $offset + $h; $i++) {
            if ($i -ge $end) { Write-Host (''.PadRight($w)); continue }
            $it   = $items[$i]
            $box  = if ($it.Checked) { '[x]' } else { '[ ]' }
            $cur  = if ($i -eq $pos) { '>' } else { ' ' }
            $line = (' {0} {1} {2,-22} {3}' -f $cur, $box, $it.Name, $it.Note)
            if ($line.Length -gt $w) { $line = $line.Substring(0, $w) }
            $line = $line.PadRight($w)
            if ($i -eq $pos)       { Write-Host $line -ForegroundColor Black -BackgroundColor Gray }
            elseif ($it.Checked)   { Write-Host $line -ForegroundColor Green }
            else                   { Write-Host $line }
        }
        $info = if ($items.Count -gt $h) { '  ({0}-{1} of {2}, PgUp/PgDn)' -f ($offset + 1), $end, $items.Count } else { '' }
        Write-Host ($info.PadRight($w)) -ForegroundColor DarkGray

        $k = [Console]::ReadKey($true)
        switch ($k.Key) {
            'UpArrow'   { if ($pos -gt 0) { $pos-- } else { $pos = $items.Count - 1 } }
            'DownArrow' { if ($pos -lt $items.Count - 1) { $pos++ } else { $pos = 0 } }
            'PageUp'    { $pos = [Math]::Max(0, $pos - $h) }
            'PageDown'  { $pos = [Math]::Min($items.Count - 1, $pos + $h) }
            'Home'      { $pos = 0 }
            'End'       { $pos = $items.Count - 1 }
            'Spacebar'  { $items[$pos].Checked = -not $items[$pos].Checked }
            'Enter'     { Clear-Host; return $true }
            'Escape'    {
                for ($j = 0; $j -lt $items.Count; $j++) { $items[$j].Checked = $orig[$j] }
                Clear-Host; return $false
            }
        }
    }
}

function Invoke-PhpConfig([string]$q, [switch]$Fresh) {
    if ($q) {
        $v = Resolve-Version $q
        if (-not $v) { throw "PHP '$q' not found in $PhpRoot (installed: phpvm list)" }
    } else {
        $cur = Get-CurrentTarget
        if (-not $cur) { throw 'No active version. Use: phpvm config <version>' }
        $v = Get-Versions | Where-Object { $_.Path -ieq $cur } | Select-Object -First 1
        if (-not $v) { throw "Active version not found: $cur" }
    }

    $ini = Join-Path $v.Path 'php.ini'
    if (-not (Test-Path -LiteralPath $ini)) {
        Write-Host "$($v.Name) has no php.ini - creating one with the default settings first." -ForegroundColor Yellow
        New-PhpIni $v.Path
        $Fresh = $true
    }
    $enc    = [Text.Encoding]::GetEncoding(28591)
    $orig   = [IO.File]::ReadAllText($ini, $enc)
    $t      = $orig
    $extDir = Join-Path $v.Path 'ext'
    $changes = New-Object System.Collections.Generic.List[string]

    Write-Host ''
    Write-Host "phpvm config - PHP $($v.Version) ($($v.Name))" -ForegroundColor Cyan
    Write-Host "  $ini" -ForegroundColor DarkGray
    if ($Fresh) { Write-Host '  Defaults are already filled in - press Enter to keep them.' -ForegroundColor DarkGray }
    if ($AssumeDefaults) {
        Write-Host '  non-interactive mode - php.ini left as it is' -ForegroundColor DarkGray
        Sync-CliIni $v.Name
        return
    }

    # ---- step 1: settings
    Write-Host ''
    if (Read-YesNo 'Step 1/2 - change PHP settings (memory, limits, errors, mail)?' $true) {
        Write-Host '  Enter = keep the current value.' -ForegroundColor DarkGray
        $n = 0
        foreach ($s in $ConfigSettings) {
            $n++
            $curVal = Get-IniValue $t $s.Key
            $shown  = if ($null -eq $curVal) { '(not set)' } else { $curVal }
            Write-Host ''
            Write-Host ("  [{0}/{1}] {2}" -f $n, $ConfigSettings.Count, $s.Key) -ForegroundColor White
            Write-Host "        $($s.Desc)" -ForegroundColor DarkGray
            $a = Read-Host "        value [$shown]"
            if ($a -and $a.Trim() -ne $curVal) {
                Set-IniValue ([ref]$t) $s.Key $a.Trim()
                $changes.Add(("{0}: {1} -> {2}" -f $s.Key, $shown, $a.Trim()))
            }
        }
    }

    # ---- step 2: extensions
    Write-Host ''
    if (Read-YesNo 'Step 2/2 - choose extensions (checkbox list)?' $true) {
        $active = Get-ActiveExtensions $t
        $items  = New-Object System.Collections.Generic.List[object]
        $names  = @{}
        if (Test-Path -LiteralPath $extDir) {
            foreach ($f in Get-ChildItem -LiteralPath $extDir -Filter 'php_*.dll' | Sort-Object Name) {
                $nm = Get-ExtName $f.Name
                if ($nm -in @('dl_test', 'zend_test')) { continue }
                $names[$nm] = $true
                $base = ($nm -split '-')[0]
                $note = if ($ExtInfo.ContainsKey($base)) { $ExtInfo[$base] } else { '' }
                if (Test-ZendExt $nm) { $note = "$note  [zend]".Trim() }
                $items.Add([pscustomobject]@{ Name = $nm; Checked = [bool]$active[$nm]; Was = [bool]$active[$nm]; Note = $note })
            }
        }
        # enabled in php.ini but no .dll in ext\ (built-in, or a broken entry)
        foreach ($nm in $active.Keys) {
            if (-not $names.ContainsKey($nm) -and $nm -notlike 'ioncube*') {
                $items.Add([pscustomobject]@{ Name = $nm; Checked = $true; Was = $true; Note = '! no .dll in ext\ - uncheck to remove the line' })
            }
        }
        $arr = $items.ToArray()
        if ($arr.Count -eq 0) {
            Write-Host "  No extensions found in $extDir" -ForegroundColor Yellow
        } elseif (Select-Checkboxes "Extensions - PHP $($v.Version) ($($arr.Count) available)" $arr) {
            foreach ($it in $arr) {
                if ($it.Checked -eq $it.Was) { continue }
                if ($it.Checked) {
                    if (Test-ZendExt $it.Name) { [void](Enable-IniExtension ([ref]$t) $extDir $it.Name -Zend) }
                    else                       { [void](Enable-IniExtension ([ref]$t) $extDir $it.Name) }
                    $changes.Add("+ $($it.Name)")
                } else {
                    Disable-IniExtension ([ref]$t) $it.Name
                    $changes.Add("- $($it.Name)")
                }
            }
        } else {
            Write-Host '  Extension changes cancelled.' -ForegroundColor DarkGray
        }
    }

    # ---- summary + save
    Write-Host ''
    if ($changes.Count -eq 0) {
        Write-Host 'No changes.' -ForegroundColor DarkGray
        if ($Fresh) { Sync-CliIni $v.Name }
        return
    }
    Write-Host "Changes for PHP $($v.Version):" -ForegroundColor Cyan
    foreach ($c in $changes) { Write-Host "  $c" }
    Write-Host ''
    if (-not (Read-YesNo 'Save to php.ini (and php-cli.ini)?' $true)) {
        Write-Host 'Nothing saved.' -ForegroundColor Yellow
        if ($Fresh) { Sync-CliIni $v.Name }
        return
    }

    if (-not $Fresh) {
        $bak = "$ini.$(Get-Date -Format 'yyyyMMdd-HHmmss').bak"
        Copy-Item -LiteralPath $ini -Destination $bak
        Write-Host "  backup: $bak" -ForegroundColor DarkGray
    }
    [IO.File]::WriteAllText($ini, $t, $enc)
    Write-Host '  php.ini saved' -ForegroundColor Green
    Sync-CliIni $v.Name

    # quick check: startup warnings (missing .dll, bad values)
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $out = & (Join-Path $v.Path 'php.exe') -c $ini -v 2>&1
    $ErrorActionPreference = $prevEap
    $code = $LASTEXITCODE
    $warn = @($out | Where-Object { "$_" -match 'Warning|Error' })
    if ($warn) { foreach ($w in $warn) { Write-Host "  ! $w" -ForegroundColor Yellow } }
    elseif ($code -ne 0) { Write-Host "  ! php.exe exited with code $code" -ForegroundColor Yellow }
    else       { Write-Host '  PHP starts without warnings.' -ForegroundColor Green }
}

# ---------------------------------------------------------------- commands

function Show-Help {
    Write-Host "phpvm $PhpvmVersion - PHP version manager for Windows" -ForegroundColor Cyan
    @'

  phpvm <version>         switch, e.g.  phpvm 8.2   phpvm 7.4.33   phpvm 8
  phpvm use <version>     same as above
  phpvm list              installed versions (* = active)
  phpvm current           active version

  phpvm available         newest version of every branch on downloads.php.net
  phpvm available 8.4     all 8.4.x versions available for download
  phpvm install 8.5       download newest 8.5.x, then run the config wizard
  phpvm install 8.5.2     download exactly 8.5.2
                          options: nts | ts (skip the question), x86, force
  phpvm uninstall 8.2     delete an installed version

  phpvm config            settings + extensions (checkboxes) for the ACTIVE version
  phpvm config 8.4        ... for a given version

  phpvm sync-cli          regenerate php-cli.ini from php.ini for the ACTIVE version
  phpvm sync-cli 8.2      ... for a given version
  phpvm sync-cli all      ... for all versions
                          (php-cli.ini = copy of php.ini with memory_limit = -1;
                           PHP CLI reads it INSTEAD of php.ini)

  phpvm setup             one-time setup: versions folder, PATH, conflict check
  phpvm root              show / change the versions folder (e.g. MAMP's C:\MAMP\bin\php)
  phpvm root <path>       use <path> as the versions folder
  phpvm doctor            check PATH for conflicting php.exe / php.bat
  phpvm version           phpvm version
  phpvm self-update       update phpvm from GitHub releases
  phpvm self-uninstall    remove phpvm from PATH (and optionally all PHP versions)
  phpvm help              this help
'@ | Write-Host
    Write-Host "  PHP versions: $PhpRoot" -ForegroundColor DarkGray
    $sf = if (Test-Path -LiteralPath $SettingsFile) { $SettingsFile } else { "$SettingsFile (not created - see settings.example.json)" }
    Write-Host "  Settings:     $sf" -ForegroundColor DarkGray
}

function Show-List {
    $cur = Get-CurrentTarget
    $all = @(Get-Versions)
    if (-not $all) { Write-Host "No PHP versions (folders with php.exe) found in $PhpRoot"; return }
    foreach ($v in $all) {
        if ($cur -and ($v.Path -ieq $cur)) {
            Write-Host ("  * {0,-10} {1}" -f $v.Version, $v.Name) -ForegroundColor Green
        } else {
            Write-Host ("    {0,-10} {1}" -f $v.Version, $v.Name)
        }
    }
}

function Show-Current {
    $cur = Get-CurrentTarget
    if (-not $cur) { Write-Host 'No active version. Run: phpvm <version>' -ForegroundColor Yellow; return }
    $ver = Get-PhpVersionFromExe (Join-Path $Current 'php.exe')
    if (-not $ver) { $ver = '?' }
    Write-Host "PHP $ver  ->  $cur"
}

function Use-Version([string]$q) {
    if (-not $q) { throw 'Usage: phpvm use <version>' }
    $v = Resolve-Version $q
    if (-not $v) {
        Write-Host "PHP '$q' not found in $PhpRoot. Installed:" -ForegroundColor Red
        Show-List
        Write-Host "To download it: phpvm install $q" -ForegroundColor Cyan
        exit 1
    }

    $item = Get-Item -LiteralPath $Current -Force -ErrorAction SilentlyContinue
    if ($item) {
        if (-not $item.LinkType) {
            throw "$Current is a regular folder, not a junction. Rename/move it and run again."
        }
        $item.Delete()   # removes only the junction, never the target
    }
    New-Item -ItemType Junction -Path $Current -Target $v.Path | Out-Null

    Write-Host "Now using PHP $($v.Version) " -NoNewline -ForegroundColor Green
    Write-Host "($($v.Path))" -ForegroundColor DarkGray
}

function Show-Available([string]$q) {
    $q = "$q".Trim().TrimStart('v', 'V')
    $builds = @(Get-RemoteBuilds | Where-Object { $_.Arch -eq 'x64' })
    if ($q) { $builds = @($builds | Where-Object { Test-VersionMatch $_.Version $q }) }
    if (-not $builds) { Write-Host "No PHP '$q' builds found on downloads.php.net" -ForegroundColor Yellow; return }

    $installed = @{}
    foreach ($i in @(Get-Versions)) { $installed[$i.Version] = $true }

    $groups = $builds | Group-Object Version | Sort-Object { [version]$_.Name } -Descending
    if (-not $q) {
        # newest per branch only
        $groups = $groups | Group-Object { ([version]$_.Name).ToString(2) } | ForEach-Object { $_.Group[0] } |
                  Sort-Object { [version]$_.Name } -Descending
    }
    foreach ($g in $groups) {
        $types = @()
        if ($g.Group | Where-Object { $_.Nts })       { $types += 'nts' }
        if ($g.Group | Where-Object { -not $_.Nts })  { $types += 'ts' }
        $vc   = ($g.Group | Select-Object -First 1).Vc
        $mark = if ($installed.ContainsKey($g.Name)) { '  [installed]' } else { '' }
        Write-Host ("  {0,-10} {1,-7} {2}{3}" -f $g.Name, ($types -join '/'), $vc, $mark) -ForegroundColor $(if ($mark) { 'Green' } else { 'Gray' })
    }
    if (-not $q) { Write-Host '  (newest per branch; all of a branch: phpvm available 8.4)' -ForegroundColor DarkGray }
}

function Read-Choice([object[]]$options, [int]$default = 0) {
    # options: @{ Label = '...'; Lines = @('description', ...) } ; returns the chosen index
    if ($AssumeDefaults) { Write-Host "  Selected (default): $($options[$default].Label)"; return $default }
    $interactive = $true
    try { if ([Console]::IsInputRedirected) { $interactive = $false } } catch { $interactive = $false }
    if (-not $interactive) {
        for ($i = 0; $i -lt $options.Count; $i++) {
            Write-Host ("  [{0}] {1}" -f ($i + 1), $options[$i].Label)
            foreach ($l in $options[$i].Lines) { Write-Host "      $l" }
        }
        $a = Read-Host "Choice [$($default + 1)]"
        if ($a -match '^\d+$' -and [int]$a -ge 1 -and [int]$a -le $options.Count) { return [int]$a - 1 }
        return $default
    }

    $w = [Math]::Max(40, [Console]::WindowWidth - 1)
    $height = 1                                   # hint line
    foreach ($o in $options) { $height += 2 + @($o.Lines).Count }   # label + lines + blank
    $sel = $default
    $first = $true
    $top = 0
    while ($true) {
        if ($first) { $first = $false } else { [Console]::SetCursorPosition(0, $top) }
        for ($i = 0; $i -lt $options.Count; $i++) {
            $o = $options[$i]
            if ($i -eq $sel) {
                Write-Host '  > ' -NoNewline -ForegroundColor Cyan
                Write-Host (" {0} " -f $o.Label) -ForegroundColor Black -BackgroundColor Cyan -NoNewline
                Write-Host (''.PadRight([Math]::Max(0, $w - $o.Label.Length - 6)))
            } else {
                Write-Host ("     {0} " -f $o.Label).PadRight($w)
            }
            foreach ($l in $o.Lines) {
                $line = "      $l"
                if ($line.Length -gt $w) { $line = $line.Substring(0, $w) }
                Write-Host $line.PadRight($w) -ForegroundColor $(if ($i -eq $sel) { 'Gray' } else { 'DarkGray' })
            }
            Write-Host (''.PadRight($w))
        }
        Write-Host ('  Up/Down: choose   Enter: confirm'.PadRight($w)) -ForegroundColor DarkGray
        $top = [Math]::Max(0, [Console]::CursorTop - $height)     # correct even if the console scrolled

        $k = ([Console]::ReadKey($true)).Key.ToString()
        switch ($k) {
            { $_ -in 'UpArrow', 'LeftArrow' }                { $sel = if ($sel -gt 0) { $sel - 1 } else { $options.Count - 1 } }
            { $_ -in 'DownArrow', 'RightArrow', 'Tab' }      { $sel = ($sel + 1) % $options.Count }
            { $_ -match '^D(\d)$' -and [int]$Matches[1] -ge 1 -and [int]$Matches[1] -le $options.Count } { $sel = [int]$Matches[1] - 1 }
            'Enter' {
                Write-Host ("  Selected: {0}" -f $options[$sel].Label) -ForegroundColor Green
                return $sel
            }
        }
    }
}

function Read-BuildType([string]$version, [bool]$ntsAvail, [bool]$tsAvail) {
    if (-not $tsAvail)  { return $true }
    if (-not $ntsAvail) { return $false }
    Write-Host ''
    Write-Host "Build type for PHP ${version}:" -ForegroundColor Cyan
    Write-Host ''
    $opts = @(
        @{ Label = 'NTS - Non Thread Safe   (recommended)'; Lines = @(
            'For: CLI (php, composer, wp-cli, artisan, phpcs), PhpStorm,',
            'php-cgi / FastCGI (MAMP PRO, nginx, IIS, Apache + mod_fcgid).',
            'No thread-locking overhead, so it is a bit faster.') }
        @{ Label = 'TS  - Thread Safe'; Lines = @(
            'Needed only when Apache loads PHP as a module',
            '(LoadModule php_module ...\php8apache2_4.dll) - Apache on Windows',
            'runs threads, so mod_php must be thread safe.') }
    )
    $i = Read-Choice $opts 0
    Write-Host '  Both work the same from the command line. Extra .dll extensions' -ForegroundColor DarkGray
    Write-Host '  (xdebug, imagick, redis, ...) must be downloaded for the same type.' -ForegroundColor DarkGray
    return ($i -eq 0)
}

function Install-PhpVersion([string]$q, [string[]]$opts) {
    if (-not $q) {
        throw "Usage: phpvm install <version> [nts|ts] [x86] [force]   (PATH setup is now: phpvm setup)"
    }
    $q = $q.Trim().TrimStart('v', 'V')
    $o = @($opts | Where-Object { $_ } | ForEach-Object { "$_".TrimStart('-', '/').ToLower() })
    $arch  = if ($o -contains 'x86') { 'x86' } else { 'x64' }
    $force = $o -contains 'force'
    $nts   = $null
    if ($o -contains 'nts') { $nts = $true }
    if ($o -contains 'ts')  { $nts = $false }

    Write-Host 'Reading release list from downloads.php.net ...' -ForegroundColor DarkGray
    $cand = @(Get-RemoteBuilds | Where-Object { $_.Arch -eq $arch -and (Test-VersionMatch $_.Version $q) })
    if (-not $cand) {
        Write-Host "PHP '$q' ($arch) not found on downloads.php.net." -ForegroundColor Red
        Write-Host 'Available: phpvm available' -ForegroundColor Cyan
        exit 1
    }
    $ver  = $cand[0].Version                          # sorted: highest first
    $same = @($cand | Where-Object { $_.Version -eq $ver })

    if ($null -eq $nts) {
        $nts = Read-BuildType $ver ([bool]($same | Where-Object { $_.Nts })) ([bool]($same | Where-Object { -not $_.Nts }))
    }
    $b = $same | Where-Object { $_.Nts -eq $nts } | Select-Object -First 1
    if (-not $b) { throw "PHP $ver has no $(if ($nts) {'NTS'} else {'TS'}) build for $arch" }

    if (-not (Test-Path -LiteralPath $PhpRoot)) { New-Item -ItemType Directory -Path $PhpRoot -Force | Out-Null }
    $type   = if ($nts) { 'nts' } else { 'ts' }
    $name   = "php-$ver-$type" + $(if ($arch -eq 'x86') { '-x86' } else { '' })
    $target = Join-Path $PhpRoot $name

    if (Test-Path -LiteralPath $target) {
        if (-not $force) {
            Write-Host "$target already exists. Switch: phpvm $name   Reinstall: phpvm install $ver $type force" -ForegroundColor Yellow
            exit 1
        }
        $cur = Get-CurrentTarget
        if ($cur -and $cur -ieq $target.TrimEnd('\')) { throw "$name is the active version - switch to another one first (phpvm <version>)" }
        Remove-Item -LiteralPath $target -Recurse -Force
    }

    Write-Host ''
    Write-Host "Installing PHP $ver $($type.ToUpper()) $arch ($($b.Vc))" -ForegroundColor Cyan
    Write-Host "  $($b.Url)" -ForegroundColor DarkGray

    # download
    $tmp = Join-Path ([IO.Path]::GetTempPath()) $b.File
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $wc = New-Object System.Net.WebClient
    $wc.Headers['User-Agent'] = 'phpvm'
    try { $wc.DownloadFile($b.Url, $tmp) } finally { $wc.Dispose() }
    Write-Host ('  downloaded ({0:N1} MB)' -f ((Get-Item -LiteralPath $tmp).Length / 1MB))

    # verify SHA256 (sha256sum.txt next to the zip, when the server has one)
    $sums = $null
    try { $sums = Get-WebText ($b.Dir + 'sha256sum.txt') } catch {}
    $line = if ($sums) { ($sums -split "`n") | Where-Object { $_ -match [regex]::Escape($b.File) } | Select-Object -First 1 } else { $null }
    if ($line -and $line -match '([0-9a-fA-F]{64})') {
        $expected = $Matches[1]
        $actual   = (Get-FileHash -LiteralPath $tmp -Algorithm SHA256).Hash
        if ($actual -ine $expected) { Remove-Item -LiteralPath $tmp -Force; throw "SHA256 mismatch for $($b.File) - download removed" }
        Write-Host '  SHA256 OK' -ForegroundColor Green
    } else {
        Write-Host '  (no checksum published for this file - not verified)' -ForegroundColor DarkGray
    }

    # extract
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::ExtractToDirectory($tmp, $target)
    Remove-Item -LiteralPath $tmp -Force
    Write-Host "  extracted to $target"

    # php.ini with defaults, then the wizard (defaults pre-filled) + php-cli.ini
    New-PhpIni $target
    Invoke-PhpConfig $name -Fresh

    # smoke test
    $exe = Join-Path $target 'php.exe'
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'      # PHP warnings on stderr must not abort the script
    $out = & $exe -v 2>&1
    $ErrorActionPreference = $prevEap
    if ($LASTEXITCODE -ne 0) {
        Write-Host ''
        Write-Host "  ! php.exe did not start (exit code $LASTEXITCODE)." -ForegroundColor Red
        Write-Host "    Usually a missing / too old Visual C++ Redistributable ($($b.Vc) build)." -ForegroundColor Yellow
        Write-Host "    Install the latest x64 one: https://aka.ms/vc14/vc_redist.x64.exe" -ForegroundColor Yellow
        exit 1
    }
    $warn = @($out | Where-Object { "$_" -match 'Warning|Error' })
    Write-Host "  $(@($out)[0])" -ForegroundColor Green
    foreach ($w in $warn) { Write-Host "  ! $w" -ForegroundColor Yellow }

    Write-Host ''
    if (Read-YesNo "Switch to PHP $ver now?") { Use-Version $name }
    else { Write-Host "Switch later with: phpvm $name" -ForegroundColor Cyan }
}

function Sync-CliIni([string]$q) {
    if (-not $q) {
        $cur = Get-CurrentTarget
        if (-not $cur) { throw 'No active version. Use: phpvm sync-cli <version> | all' }
        $targets = @(Get-Versions | Where-Object { $_.Path -ieq $cur })
    } elseif ($q -ieq 'all') {
        $targets = @(Get-Versions)
    } else {
        $v = Resolve-Version $q
        if (-not $v) { throw "PHP '$q' not found in $PhpRoot" }
        $targets = @($v)
    }

    $enc = [Text.Encoding]::GetEncoding(28591)   # byte-for-byte, keeps original encoding
    $rx  = [regex]'(?m)^[ \t]*memory_limit[ \t]*=.*?(?=\r?$)'
    $hdr = "; php-cli.ini - used by PHP CLI INSTEAD of php.ini`r`n" +
           "; Generated by 'phpvm sync-cli' from php.ini (only change: memory_limit = -1).`r`n" +
           "; Do not edit - edit php.ini and run 'phpvm sync-cli' again.`r`n`r`n"

    foreach ($v in $targets) {
        $src = Join-Path $v.Path 'php.ini'
        $dst = Join-Path $v.Path 'php-cli.ini'
        if (-not (Test-Path -LiteralPath $src)) {
            Write-Host "  - $($v.Version) ($($v.Name)): no php.ini, skipped" -ForegroundColor Yellow
            continue
        }
        $text = [IO.File]::ReadAllText($src, $enc)
        if ($rx.IsMatch($text)) { $text = $rx.Replace($text, 'memory_limit = -1', 1) }
        else { $text = $text.TrimEnd() + "`r`n`r`nmemory_limit = -1`r`n" }
        [IO.File]::WriteAllText($dst, $hdr + $text, $enc)
        Write-Host "  + $($v.Version) ($($v.Name)): php-cli.ini synced" -ForegroundColor Green
    }
}

function Test-Conflicts {
    $ok = $true
    $curNorm = $Current.TrimEnd('\')

    # PATH as a NEW terminal will see it: system PATH first, then user PATH.
    $combined = (Get-RegistryPath 'Machine') + ';' + (Get-RegistryPath 'User')
    $dirs = $combined -split ';' | Where-Object { $_.Trim() } |
            ForEach-Object { [Environment]::ExpandEnvironmentVariables($_.Trim()).TrimEnd('\') }

    if (-not ($dirs | Where-Object { $_ -ieq $curNorm })) {
        Write-Host "  ! $Current is not in PATH - run: phpvm setup" -ForegroundColor Yellow
        $ok = $false
    }

    foreach ($d in $dirs) {
        if ($d -ieq $curNorm) { break }   # anything after 'current' is shadowed, so harmless
        foreach ($n in 'php.exe', 'php.bat', 'php.cmd') {
            try { $p = Join-Path $d $n } catch { continue }
            if (Test-Path -LiteralPath $p -ErrorAction SilentlyContinue) {
                Write-Host "  ! $p is earlier in PATH than $Current - remove that PATH entry or rename the file" -ForegroundColor Yellow
                $ok = $false
            }
        }
    }

    foreach ($scope in 'Process', 'User', 'Machine') {
        $rc = [Environment]::GetEnvironmentVariable('PHPRC', $scope)
        if ($rc) {
            Write-Host "  ! PHPRC is set ($scope): '$rc' - it overrides php.ini of the selected version, consider removing it" -ForegroundColor Yellow
            $ok = $false
        }
    }

    if ($ok) { Write-Host '  OK - no conflicts found.' -ForegroundColor Green }
    return $ok
}

function Install-Phpvm {
    $oldCurrent = $Current
    if (-not $AssumeDefaults) { Select-PhpRoot | Out-Null }
    if (-not (Test-Path -LiteralPath $PhpRoot)) { New-Item -ItemType Directory -Path $PhpRoot -Force | Out-Null }
    if ($oldCurrent -ine $Current) {
        Remove-UserPathEntries @($oldCurrent)
        $item = Get-Item -LiteralPath $oldCurrent -Force -ErrorAction SilentlyContinue
        if ($item -and $item.LinkType) { $item.Delete() }       # old "current" link in the previous folder
    }

    $want = Install-PhpvmPath

    # Also broadcasts WM_SETTINGCHANGE so new terminals/Explorer pick up the new PATH.
    [Environment]::SetEnvironmentVariable('PHPVM_ROOT', $PhpRoot, 'User')

    Write-Host "User PATH updated: $($want -join ' ; ')" -ForegroundColor Green

    if (-not (Get-CurrentTarget)) {
        $top = @(Get-Versions) | Select-Object -First 1
        if ($top) { Use-Version $top.Name }
    }

    Write-Host ''
    Write-Host 'Conflict check:'
    [void](Test-Conflicts)
    Write-Host ''
    Write-Host "PHP versions folder: $PhpRoot" -ForegroundColor DarkGray
    Write-Host 'Open a NEW terminal, then: phpvm available  /  phpvm install 8.4' -ForegroundColor Cyan
}

function Install-PhpvmPath {
    # Prepend 'current' + phpvm folder to USER PATH (keeps REG_EXPAND_SZ and %VARS% intact).
    $want = @($Current.TrimEnd('\'))
    if ($ScriptDir -notmatch '\\scoop\\apps\\') { $want += $ScriptDir }      # Scoop provides its own shim
    $want = $want | Select-Object -Unique
    $key  = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $true)
    $raw  = "$($key.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames))"

    $rest = New-Object System.Collections.Generic.List[string]
    foreach ($p in ($raw -split ';')) {
        if (-not $p.Trim()) { continue }
        $norm = $p.Trim().TrimEnd('\')
        if ($want | Where-Object { $_ -ieq $norm }) { continue }
        $rest.Add($p)
    }
    $newPath = (@($want) + $rest) -join ';'
    $key.SetValue('Path', $newPath, [Microsoft.Win32.RegistryValueKind]::ExpandString)
    $key.Close()
    return $want
}

# ---------------------------------------------------------------- versions folder (root)

function Get-PhpRootCandidates {
    # current root first, then folders of other PHP stacks that exist on this PC
    $list = New-Object System.Collections.Generic.List[object]
    $seen = @{}
    $add = {
        param($path, $name)
        $key = $path.TrimEnd('\', '/').ToLower()
        if ($seen.ContainsKey($key)) { return }
        $seen[$key] = $true
        $list.Add([pscustomobject]@{ Path = $path.TrimEnd('\', '/'); Name = $name; Count = @(Get-Versions $path).Count; App = $app })
    }
    $label = if ($env:PHPVM_ROOT -or ($UserSettings -and $UserSettings.root)) { 'current setting' } else { 'phpvm default' }
    $app = $false; & $add $PhpRoot $label
    $app = $true
    foreach ($k in $KnownPhpFolders) {
        if (Test-Path -LiteralPath $k.Path) { & $add $k.Path $k.Name }
    }
    return $list.ToArray()
}

function Test-FolderWritable([string]$path) {
    try {
        if (-not (Test-Path -LiteralPath $path)) { New-Item -ItemType Directory -Path $path -Force | Out-Null }
        $probe = Join-Path $path ('.phpvm-write-test-' + [guid]::NewGuid().ToString('N'))
        Set-Content -LiteralPath $probe -Value 'x'
        Remove-Item -LiteralPath $probe -Force
        return $true
    } catch { return $false }
}

function Set-PhpRootVariables([string]$path) {
    $script:PhpRoot = $path.TrimEnd('\', '/')
    $script:Current = Join-Path $script:PhpRoot 'current'
}

function Select-PhpRoot {
    # interactive choice of the folder for PHP versions; returns the chosen path
    Write-Host ''
    Write-Host 'Where are (or will be) your PHP versions stored?' -ForegroundColor Cyan
    Write-Host '  phpvm keeps one sub-folder per version there (e.g. php-8.4.28-nts) plus a "current" link.' -ForegroundColor DarkGray
    Write-Host '  You can point it at the PHP folder of MAMP, Laragon or WampServer to use the versions you already have.' -ForegroundColor DarkGray
    Write-Host ''

    $cands = @(Get-PhpRootCandidates)
    $opts  = @()
    foreach ($c in $cands) {
        $found = if ($c.Count -gt 0) { "$($c.Count) PHP version(s) found" } else { 'empty / new folder' }
        $lines = @($found)
        if ($c.App) {
            $lines += "$($c.Name): websites keep using that app's own PHP settings;"
            $lines += 'phpvm switches PHP for the command line and IDEs.'
        }
        $opts += @{ Label = "$($c.Path)   ($($c.Name))"; Lines = $lines }
    }
    $opts += @{ Label = 'Other folder...'; Lines = @('type a path (it is created if it does not exist)') }

    $i = Read-Choice $opts 0
    if ($i -lt $cands.Count) {
        $path = $cands[$i].Path
    } else {
        $path = ''
        while (-not $path) {
            $a = (Read-Host '  Folder for PHP versions').Trim().Trim('"')
            if ($a) { $path = [Environment]::ExpandEnvironmentVariables($a) }
        }
    }

    if (-not (Test-FolderWritable $path)) {
        Write-Host "  ! Cannot write to $path - keeping $PhpRoot" -ForegroundColor Yellow
        return $PhpRoot
    }
    Set-PhpRootVariables $path
    Write-Host "  PHP versions folder: $PhpRoot" -ForegroundColor Green
    return $PhpRoot
}

function Invoke-PhpRoot([string]$path) {
    # phpvm root            -> show (and optionally change)
    # phpvm root <path>     -> change directly
    $old = $Current
    if (-not $path) {
        Write-Host "PHP versions folder: $PhpRoot  ($(@(Get-Versions).Count) version(s))"
        if (-not (Read-YesNo 'Change it?' $false)) { return }
        Select-PhpRoot | Out-Null
    } else {
        $path = [Environment]::ExpandEnvironmentVariables($path.Trim().Trim('"'))
        if (-not (Test-FolderWritable $path)) { throw "Cannot write to $path" }
        Set-PhpRootVariables $path
    }
    if ($old -ieq $Current) { Write-Host 'Unchanged.'; return }

    # move the PATH entry and the "current" link to the new folder
    $oldTarget = $null
    $item = Get-Item -LiteralPath $old -Force -ErrorAction SilentlyContinue
    if ($item -and $item.LinkType) { $oldTarget = Split-Path -Leaf (@($item.Target)[0]); $item.Delete() }
    Remove-UserPathEntries @($old)
    Install-PhpvmPath
    [Environment]::SetEnvironmentVariable('PHPVM_ROOT', $PhpRoot, 'User')
    Write-Host "PHP versions folder changed to $PhpRoot" -ForegroundColor Green

    $versions = @(Get-Versions)
    $same = if ($oldTarget) { $versions | Where-Object { $_.Name -ieq $oldTarget } | Select-Object -First 1 } else { $null }
    if ($same) { Use-Version $same.Name }
    elseif ($versions) { Write-Host "Found $($versions.Count) version(s) - choose one: phpvm <version>   (phpvm list)" -ForegroundColor Cyan }
    else { Write-Host 'No PHP versions there yet - phpvm install 8.4' -ForegroundColor Cyan }
    Write-Host 'Open a NEW terminal for the PATH change.' -ForegroundColor DarkGray
}

# ---------------------------------------------------------------- maintenance

function Uninstall-PhpVersion([string]$q) {
    if (-not $q) { throw 'Usage: phpvm uninstall <version>   (to remove phpvm itself: phpvm self-uninstall)' }
    $v = Resolve-Version $q
    if (-not $v) { throw "PHP '$q' not found in $PhpRoot (installed: phpvm list)" }
    $cur = Get-CurrentTarget
    if ($cur -and $cur -ieq $v.Path) { throw "$($v.Name) is the active version - switch to another one first (phpvm <version>)" }
    if (-not (Read-YesNo "Delete PHP $($v.Version) ($($v.Path))?" $false)) { Write-Host 'Cancelled.'; return }
    Remove-Item -LiteralPath $v.Path -Recurse -Force
    Write-Host "Removed $($v.Name)" -ForegroundColor Green
}

function Remove-UserPathEntries([string[]]$entries) {
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $true)
    $raw = "$($key.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames))"
    $keep = foreach ($p in ($raw -split ';')) {
        if (-not $p.Trim()) { continue }
        $norm = [Environment]::ExpandEnvironmentVariables($p.Trim()).TrimEnd('\')
        if ($entries | Where-Object { $_.TrimEnd('\') -ieq $norm }) { continue }
        $p
    }
    $key.SetValue('Path', (@($keep) -join ';'), [Microsoft.Win32.RegistryValueKind]::ExpandString)
    $key.Close()
}

function Uninstall-Self {
    Write-Host 'This removes phpvm from your user PATH and deletes the "current" link.' -ForegroundColor Yellow
    if (-not (Read-YesNo 'Uninstall phpvm?' $false)) { Write-Host 'Cancelled.'; return }

    Remove-UserPathEntries @($Current, $ScriptDir)
    $item = Get-Item -LiteralPath $Current -Force -ErrorAction SilentlyContinue
    if ($item -and $item.LinkType) { $item.Delete() }
    [Environment]::SetEnvironmentVariable('PHPVM_ROOT', $null, 'User')   # also broadcasts the PATH change
    Write-Host '  PATH entries and PHPVM_ROOT removed' -ForegroundColor Green

    $versions = @(Get-Versions)
    if ($versions.Count -gt 0 -and (Read-YesNo "Also delete all $($versions.Count) PHP versions in $PhpRoot?" $false)) {
        foreach ($v in $versions) { Remove-Item -LiteralPath $v.Path -Recurse -Force }
        Write-Host '  PHP versions deleted' -ForegroundColor Green
    } elseif ($versions.Count -gt 0) {
        Write-Host "  PHP versions kept in $PhpRoot" -ForegroundColor DarkGray
    }

    if (Read-YesNo "Delete the phpvm program folder ($ScriptDir)?" $true) {
        # cmd.exe still runs phpvm.cmd - delete the folder a moment after we exit
        $cmd = "/c timeout /t 2 /nobreak >nul & rmdir /s /q `"$ScriptDir`""
        Start-Process -FilePath 'cmd.exe' -ArgumentList $cmd -WindowStyle Hidden
        Write-Host "  $ScriptDir will be deleted in a moment" -ForegroundColor Green
    }
    Write-Host 'phpvm uninstalled. Open a new terminal.' -ForegroundColor Cyan
}

function Update-Self {
    Write-Host "phpvm $PhpvmVersion - checking https://github.com/$RepoSlug/releases ..." -ForegroundColor DarkGray
    $json = Get-WebText "https://api.github.com/repos/$RepoSlug/releases/latest" | ConvertFrom-Json
    $latest = "$($json.tag_name)".TrimStart('v', 'V')
    if (-not $latest) { throw 'Could not read the latest release from GitHub' }
    if ([version]$latest -le [version]$PhpvmVersion) { Write-Host "Already up to date ($PhpvmVersion)." -ForegroundColor Green; return }

    $asset = $json.assets | Where-Object { $_.name -eq 'phpvm.zip' } | Select-Object -First 1
    if (-not $asset) { throw "Release $latest has no phpvm.zip asset" }
    if (-not (Read-YesNo "Update phpvm $PhpvmVersion -> $latest?" $true)) { return }

    $tmp = Join-Path ([IO.Path]::GetTempPath()) ("phpvm-update-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp | Out-Null
    try {
        $zip = Join-Path $tmp 'phpvm.zip'
        $wc = New-Object System.Net.WebClient
        $wc.Headers['User-Agent'] = 'phpvm'
        try { $wc.DownloadFile($asset.browser_download_url, $zip) } finally { $wc.Dispose() }

        $sumAsset = $json.assets | Where-Object { $_.name -eq 'phpvm.zip.sha256' } | Select-Object -First 1
        if ($sumAsset) {
            $expected = ((Get-WebText $sumAsset.browser_download_url) -split '\s+')[0]
            $actual   = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash
            if ($actual -ine $expected) { throw 'SHA256 mismatch - update aborted' }
        }
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [IO.Compression.ZipFile]::ExtractToDirectory($zip, (Join-Path $tmp 'x'))
        # replace program files only; settings.json is kept
        foreach ($f in Get-ChildItem -LiteralPath (Join-Path $tmp 'x') -File) {
            if ($f.Name -eq 'settings.json') { continue }
            Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $ScriptDir $f.Name) -Force
        }
        Get-ChildItem -LiteralPath $ScriptDir -File | Unblock-File -ErrorAction SilentlyContinue
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
    Write-Host "phpvm updated to $latest" -ForegroundColor Green
}

# ---------------------------------------------------------------- main

# dot-sourced (tests): load the functions only
if ($MyInvocation.InvocationName -eq '.') { return }


try {
    switch -Regex ($Command) {
        '^$|^(help|-h|--help|/\?)$'  { Show-Help; break }
        '^(list|ls)$'                { Show-List; break }
        '^current$'                  { Show-Current; break }
        '^use$'                      { Use-Version $Arg; break }
        '^(available|ls-remote)$'    { Show-Available $Arg; break }
        '^install$'                  { Install-PhpVersion $Arg $Rest; break }
        '^setup$'                    { Install-Phpvm; break }
        '^root$'                     { Invoke-PhpRoot $Arg; break }
        '^doctor$'                   { if (-not (Test-Conflicts)) { exit 2 }; break }
        '^sync-cli$'                 { Sync-CliIni $Arg; break }
        '^config$'                   { Invoke-PhpConfig $Arg; break }
        '^uninstall$'                { Uninstall-PhpVersion $Arg; break }
        '^(version|-v|--version)$'   { Write-Host "phpvm $PhpvmVersion"; break }
        '^self-update$'              { Update-Self; break }
        '^self-uninstall$'           { Uninstall-Self; break }
        default                      { Use-Version $Command }
    }
} catch {
    Write-Host "phpvm: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
