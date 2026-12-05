<#
  phpvm installer

    irm https://raw.githubusercontent.com/Hubciox555/phpvm-windows/main/install.ps1 | iex

  Optional environment variables (set them before running the line above):
    PHPVM_INSTALL_DIR   where phpvm itself goes        (default %LOCALAPPDATA%\phpvm)
    PHPVM_ROOT          where PHP versions are stored  (default %LOCALAPPDATA%\phpvm\versions)
    PHPVM_REF           install from a branch/tag instead of the latest release, e.g. main

  No administrator rights needed. Everything goes to your user profile and user PATH.
#>

function Install-PhpvmFromGitHub {
    $ErrorActionPreference = 'Stop'
    $repo  = 'Hubciox555/phpvm-windows'
    $dir   = if ($env:PHPVM_INSTALL_DIR) { $env:PHPVM_INSTALL_DIR } else { Join-Path $env:LOCALAPPDATA 'phpvm' }
    $files = @('phpvm.cmd', 'phpvm-core.ps1', 'settings.example.json', 'README.md', 'LICENSE', 'CHANGELOG.md')

    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $wc = New-Object System.Net.WebClient
    $wc.Headers['User-Agent'] = 'phpvm-installer'

    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('phpvm-install-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp | Out-Null
    try {
        $zip = Join-Path $tmp 'phpvm.zip'
        $src = $null

        if (-not $env:PHPVM_REF) {
            # latest GitHub release (phpvm.zip + phpvm.zip.sha256)
            try {
                $rel   = $wc.DownloadString("https://api.github.com/repos/$repo/releases/latest") | ConvertFrom-Json
                $asset = $rel.assets | Where-Object { $_.name -eq 'phpvm.zip' } | Select-Object -First 1
                if ($asset) {
                    Write-Host "Downloading phpvm $($rel.tag_name) ..." -ForegroundColor Cyan
                    $wc.DownloadFile($asset.browser_download_url, $zip)
                    $sum = $rel.assets | Where-Object { $_.name -eq 'phpvm.zip.sha256' } | Select-Object -First 1
                    if ($sum) {
                        $expected = ($wc.DownloadString($sum.browser_download_url) -split '\s+')[0]
                        $actual   = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash
                        if ($actual -ine $expected) { throw 'SHA256 mismatch - download corrupted, installation aborted' }
                    }
                    $src = Join-Path $tmp 'x'
                    Add-Type -AssemblyName System.IO.Compression.FileSystem
                    [IO.Compression.ZipFile]::ExtractToDirectory($zip, $src)
                }
            } catch {
                if ($_.Exception.Message -match 'SHA256') { throw }
                Write-Host "  (no release found - installing from the main branch)" -ForegroundColor DarkGray
            }
        }

        if (-not $src) {
            $ref = if ($env:PHPVM_REF) { $env:PHPVM_REF } else { 'main' }
            Write-Host "Downloading phpvm ($ref) ..." -ForegroundColor Cyan
            $wc.DownloadFile("https://github.com/$repo/archive/$ref.zip", $zip)
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            [IO.Compression.ZipFile]::ExtractToDirectory($zip, (Join-Path $tmp 'x'))
            $src = (Get-ChildItem -LiteralPath (Join-Path $tmp 'x') -Directory | Select-Object -First 1).FullName
        }

        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        foreach ($f in $files) {
            $from = Join-Path $src $f
            if (Test-Path -LiteralPath $from) { Copy-Item -LiteralPath $from -Destination (Join-Path $dir $f) -Force }
        }
        if (-not (Test-Path -LiteralPath (Join-Path $dir 'phpvm-core.ps1'))) { throw 'Download did not contain phpvm-core.ps1' }
        # files downloaded from the internet are "blocked" by Windows - unblock them
        Get-ChildItem -LiteralPath $dir -File | Unblock-File -ErrorAction SilentlyContinue
        Write-Host "  installed to $dir" -ForegroundColor Green
    } finally {
        $wc.Dispose()
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }

    # PATH + versions folder (runs in a separate process: works with any execution policy)
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $dir 'phpvm-core.ps1') setup
    Write-Host ''
    Write-Host 'Done. Open a NEW terminal and try:' -ForegroundColor Cyan
    Write-Host '  phpvm available'
    Write-Host '  phpvm install 8.4'
}

Install-PhpvmFromGitHub
