#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }
# Run:  Invoke-Pester ./tests

BeforeAll {
    $script:Fixtures = Join-Path $PSScriptRoot 'fixtures'
    $env:PHPVM_ROOT = Join-Path $TestDrive 'versions'
    $env:PHPVM_NONINTERACTIVE = '1'
    . (Join-Path (Split-Path $PSScriptRoot -Parent) 'phpvm-core.ps1')

    function New-FakePhp([string]$name, [string[]]$dlls) {
        $dir = Join-Path $env:PHPVM_ROOT $name
        New-Item -ItemType Directory -Path (Join-Path $dir 'ext') -Force | Out-Null
        Copy-Item (Join-Path $Fixtures 'php.ini-development') $dir
        New-Item -ItemType File -Path (Join-Path $dir 'php.exe') -Force | Out-Null
        foreach ($d in $dlls) { New-Item -ItemType File -Path (Join-Path $dir "ext/php_$d.dll") -Force | Out-Null }
        return $dir
    }
    function Read-Text([string]$path) { [IO.File]::ReadAllText($path) }
}

Describe 'Remote release list' {
    BeforeAll {
        Mock Get-WebText {
            if ($url -like '*archives/') { Read-Text (Join-Path $Fixtures 'listing-archives.html') }
            else                         { Read-Text (Join-Path $Fixtures 'listing.html') }
        }
    }

    It 'parses only PHP builds (no debug/devel/test packs, no sources)' {
        $b = @(Get-RemoteBuilds)
        $b.Count | Should -Be 9
        ($b | Where-Object { $_.File -match 'pack|src' }) | Should -BeNullOrEmpty
    }

    It 'detects NTS / TS, arch and compiler' {
        $b = Get-RemoteBuilds | Where-Object { $_.File -eq 'php-8.5.13-nts-Win32-vs17-x64.zip' }
        $b.Nts  | Should -BeTrue
        $b.Arch | Should -Be 'x64'
        $b.Vc   | Should -Be 'vs17'
        (Get-RemoteBuilds | Where-Object { $_.File -eq 'php-8.5.13-Win32-vs17-x64.zip' }).Nts | Should -BeFalse
    }

    It 'sorts versions numerically (8.5.13 > 8.5.10 > 8.5.2)' {
        $v = @(Get-RemoteBuilds | Where-Object { $_.Arch -eq 'x64' -and (Test-VersionMatch $_.Version '8.5') } |
               Select-Object -ExpandProperty Version -Unique)
        $v | Should -Be @('8.5.13', '8.5.10', '8.5.2')
    }

    It 'builds download URLs from the directory the file was found in' {
        (Get-RemoteBuilds | Where-Object { $_.Version -eq '8.5.2' } | Select-Object -First 1).Url |
            Should -BeLike 'https://downloads.php.net/~windows/releases/archives/php-8.5.2-*'
    }
}

Describe 'Test-VersionMatch' {
    It 'matches <v> against <q> = <r>' -ForEach @(
        @{ v = '8.5.13'; q = '8.5';    r = $true }
        @{ v = '8.5.13'; q = '8';      r = $true }
        @{ v = '8.5.13'; q = '8.5.13'; r = $true }
        @{ v = '8.5.13'; q = '8.5.1';  r = $false }
        @{ v = '8.15.0'; q = '8.1';    r = $false }
    ) {
        Test-VersionMatch $v $q | Should -Be $r
    }
}

Describe 'php.ini helpers' {
    It 'Get-ExtName normalises extension lines' {
        Get-ExtName 'php_curl.dll'                         | Should -Be 'curl'
        Get-ExtName '"C:\php\ext\php_xdebug-3.4.0.dll"'    | Should -Be 'xdebug-3.4.0'
        Get-ExtName 'OPCACHE'                              | Should -Be 'opcache'
    }

    It 'Get-IniValue returns the last active value without comments' {
        $t = "memory_limit = 128M ; comment`r`n;memory_limit = 1G`r`nmemory_limit = 256M`r`n"
        Get-IniValue $t 'memory_limit' | Should -Be '256M'
        Get-IniValue $t 'nope'         | Should -BeNullOrEmpty
    }

    It 'Set-IniValue replaces active, then commented, else appends' {
        $t = "a = 1`r`n;b = 2`r`n"
        Set-IniValue ([ref]$t) 'a' '10'
        Set-IniValue ([ref]$t) 'b' '20'
        Set-IniValue ([ref]$t) 'c' '30'
        Get-IniValue $t 'a' | Should -Be '10'
        Get-IniValue $t 'b' | Should -Be '20'
        Get-IniValue $t 'c' | Should -Be '30'
    }

    It 'Enable / Disable extensions' {
        $dir = New-FakePhp 'php-0.0.1-exttest' @('curl', 'sockets', 'xdebug')
        $t = Read-Text (Join-Path $dir 'php.ini-development')
        Enable-IniExtension ([ref]$t) (Join-Path $dir 'ext') 'curl'           | Should -BeTrue
        Enable-IniExtension ([ref]$t) (Join-Path $dir 'ext') 'xdebug' -Zend   | Should -BeTrue
        Enable-IniExtension ([ref]$t) (Join-Path $dir 'ext') 'redis'          | Should -BeFalse   # no dll
        $active = Get-ActiveExtensions $t
        $active['curl']   | Should -BeTrue
        $active['xdebug'] | Should -BeTrue
        $t | Should -Match '(?m)^zend_extension=php_xdebug\.dll'
        Disable-IniExtension ([ref]$t) 'curl'
        (Get-ActiveExtensions $t)['curl'] | Should -BeNullOrEmpty
    }
}

Describe 'New-PhpIni' {
    BeforeAll {
        $script:dir = New-FakePhp 'php-8.4.1-nts' @('curl', 'fileinfo', 'gd', 'intl', 'mbstring', 'exif', 'mysqli',
                                                      'openssl', 'pdo_mysql', 'pdo_sqlite', 'sqlite3', 'soap', 'sodium', 'opcache')
        New-PhpIni $dir
        $script:ini = Read-Text (Join-Path $dir 'php.ini')
    }

    It 'sets an absolute extension_dir on the Windows line' {
        $expected = (Join-Path $dir 'ext') -replace '\\', '/'
        Get-IniValue $ini 'extension_dir' | Should -Be $expected
        $ini | Should -Match '(?m)^; extension_dir = "\./"'       # the other example line stays commented
    }

    It 'applies the default settings' {
        Get-IniValue $ini 'memory_limit'            | Should -Be '512M'
        Get-IniValue $ini 'max_execution_time'      | Should -Be '300'
        Get-IniValue $ini 'max_input_vars'          | Should -Be '5000'
        Get-IniValue $ini 'post_max_size'           | Should -Be '256M'
        Get-IniValue $ini 'opcache.revalidate_freq' | Should -Be '0'
        Get-IniValue $ini 'date.timezone'           | Should -Be 'UTC'
    }

    It 'enables default extensions that exist and opcache as zend_extension' {
        $a = Get-ActiveExtensions $ini
        foreach ($e in 'curl', 'mbstring', 'exif', 'pdo_sqlite', 'soap', 'opcache') { $a[$e] | Should -BeTrue -Because $e }
        $a['zip']     | Should -BeNullOrEmpty      # no php_zip.dll in this fake build
        $a['sockets'] | Should -BeNullOrEmpty      # not in the default list
        $ini | Should -Match '(?m)^zend_extension=opcache'
    }

    It 'does not touch documentation examples' {
        $ini | Should -Match '(?m)^;   extension=mysqli'
    }

    It 'keeps CRLF line endings' {
        $ini | Should -Match "memory_limit = 512M`r`n"
    }

    It 'never overwrites an existing php.ini' {
        Set-Content (Join-Path $dir 'php.ini') 'custom' -NoNewline
        New-PhpIni $dir
        Read-Text (Join-Path $dir 'php.ini') | Should -Be 'custom'
    }
}

Describe 'Sync-CliIni' {
    It 'creates php-cli.ini = php.ini with memory_limit = -1' {
        $dir = New-FakePhp 'php-8.3.9-nts' @('curl')
        New-PhpIni $dir
        Sync-CliIni 'php-8.3.9-nts'
        $cli = Read-Text (Join-Path $dir 'php-cli.ini')
        Get-IniValue $cli 'memory_limit'       | Should -Be '-1'
        Get-IniValue $cli 'max_execution_time' | Should -Be '300'
        $cli | Should -Match '^; php-cli\.ini'
    }
}

Describe 'Installed versions' {
    It 'resolves the highest matching installed version' {
        New-FakePhp 'php-7.4.33-nts' @() | Out-Null
        New-FakePhp 'php-7.4.9-nts'  @() | Out-Null
        (Resolve-Version '7.4').Name   | Should -Be 'php-7.4.33-nts'
        (Resolve-Version '7.4.9').Name | Should -Be 'php-7.4.9-nts'
        Resolve-Version '5.6'          | Should -BeNullOrEmpty
    }
}

Describe 'Versions folder of other stacks (MAMP, Laragon, WampServer)' {
    BeforeAll {
        $mamp = Join-Path $TestDrive 'MAMP/bin/php'
        foreach ($v in 'php8.3.1', 'php7.4.16') {
            New-Item -ItemType Directory -Path (Join-Path $mamp $v) -Force | Out-Null
            New-Item -ItemType File -Path (Join-Path $mamp "$v/php.exe") -Force | Out-Null
        }
        New-Item -ItemType Directory -Path (Join-Path $mamp 'sessions') -Force | Out-Null   # not a PHP version
        $KnownPhpFolders = @(
            @{ Path = $mamp; Name = 'MAMP / MAMP PRO' }
            @{ Path = (Join-Path $TestDrive 'nope'); Name = 'Laragon' }
        )
    }

    It 'reads MAMP-style folder names (php8.3.1)' {
        $v = @(Get-Versions $mamp)
        $v.Count      | Should -Be 2
        $v[0].Version | Should -Be '8.3.1'
    }

    It 'offers the current folder first and only existing app folders' {
        $c = @(Get-PhpRootCandidates)
        $c[0].Path | Should -Be $PhpRoot
        $c[0].App  | Should -BeFalse
        ($c | Where-Object { $_.Name -eq 'MAMP / MAMP PRO' }).Count | Should -Be 2
        ($c | Where-Object { $_.Name -eq 'Laragon' })             | Should -BeNullOrEmpty
    }
}
