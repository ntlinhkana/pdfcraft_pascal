[CmdletBinding()]
param([string] $Destination)

$ErrorActionPreference = 'Stop'
$port = Split-Path -Parent $PSScriptRoot
$cache = Join-Path $port 'deps/downloads'
$runtime = Join-Path $port 'build/scan-runtime-3.13.17-13.0.0'
New-Item -ItemType Directory -Force -Path $cache,$runtime | Out-Null

function Get-ReleaseArchive([string] $FileName, [string] $Uri, [string] $Sha256) {
    $archive = Join-Path $cache $FileName
    if (-not (Test-Path -LiteralPath $archive -PathType Leaf)) {
        $pending = $archive + '.' + [guid]::NewGuid().ToString('N') + '.download'
        try {
            Invoke-WebRequest -UseBasicParsing -Uri $Uri -OutFile $pending -TimeoutSec 120
            if ((Get-FileHash -LiteralPath $pending -Algorithm SHA256).Hash -ne $Sha256) {
                throw "SHA-256 mismatch for $FileName"
            }
            Move-Item -LiteralPath $pending -Destination $archive
        } finally {
            if (Test-Path -LiteralPath $pending) { Remove-Item -LiteralPath $pending }
        }
    }
    if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ne $Sha256) {
        throw "SHA-256 mismatch for $archive"
    }
    return $archive
}

$python = Get-ReleaseArchive 'python-3.13.17-embed-amd64.zip' `
    'https://www.python.org/ftp/python/3.13.17/python-3.13.17-embed-amd64.zip' `
    '9E35319BFFEDAB8B36AD44D8F377CB4F1733BCEC257A0B6D04D94F01486DDB38'
$pillow = Get-ReleaseArchive 'pillow-13.0.0-cp313-cp313-win_amd64.whl' `
    'https://files.pythonhosted.org/packages/d7/ed/1b16fb66a37e1b9e41370b93b2c614c7da761a5b2a41dc333f7af4639962/pillow-13.0.0-cp313-cp313-win_amd64.whl' `
    '9DDA0788A9932776A75D8BCC020076EDC308CE2508B51F6739A45E3158B3FC42'

$complete = Join-Path $runtime '.runtime-complete'
if (-not (Test-Path -LiteralPath $complete) -or
    -not (Test-Path -LiteralPath (Join-Path $runtime 'PIL/Image.py'))) {
    $tar = Join-Path ([Environment]::SystemDirectory) 'tar.exe'
    & $tar -xf $python -C $runtime
    if ($LASTEXITCODE -ne 0) { throw 'Could not unpack the Windows CPython runtime.' }
    & $tar -xf $pillow -C $runtime
    if ($LASTEXITCODE -ne 0) { throw 'Could not unpack the Windows Pillow wheel.' }
    $dll = Join-Path $runtime 'python.exe'
    & $dll -I -B -c 'import ctypes, zlib, PIL, PIL.ImageMath; assert PIL.__version__ == "13.0.0"'
    if ($LASTEXITCODE -ne 0) { throw 'The portable image worker did not load its pinned runtime.' }
    New-Item -ItemType File -Force -Path $complete | Out-Null
}
Copy-Item -LiteralPath (Join-Path $port 'src/python/scan_worker.py') -Destination $runtime -Force
if ($Destination) {
    New-Item -ItemType Directory -Force -Path $Destination | Out-Null
    Get-ChildItem -LiteralPath $runtime | Where-Object { $_.Name -ne '.runtime-complete' } |
        Copy-Item -Destination $Destination -Recurse -Force
}
else { $runtime }
