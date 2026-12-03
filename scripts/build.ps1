[CmdletBinding()]
param(
    [string] $LazarusDir = 'C:\lazarus',
    [switch] $HeapTrace,
    [switch] $Tests,
    [switch] $Zip
)

$ErrorActionPreference = 'Stop'
$port = Split-Path -Parent $PSScriptRoot
$target = 'x86_64-win64'
$compiler = Get-ChildItem -LiteralPath (Join-Path $LazarusDir 'fpc') -Directory |
    ForEach-Object { Join-Path $_.FullName "bin/$target/fpc.exe" } |
    Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } |
    Select-Object -Last 1
if (-not $compiler) { throw "Free Pascal for $target was not found under $LazarusDir" }

$dist = Join-Path $port 'dist'
if ($HeapTrace) { $dist = Join-Path $port 'build/heap-dist' }
$build = Join-Path $port ('build/' + $(if ($HeapTrace) { 'heap' } else { 'release' }))
New-Item -ItemType Directory -Force -Path $dist,$build | Out-Null
$pdfium = Join-Path $port 'deps/pdfium/bin/pdfium.dll'
$qpdfBin = Join-Path $port 'deps/qpdf/qpdf-12.4.2-msvc64/bin'
$ocr = Join-Path $port 'deps/tesseract/x64'
$data = Join-Path $port 'deps/tessdata'
$repo = Split-Path -Parent $port
if (-not (Test-Path -LiteralPath $pdfium) -or -not (Test-Path -LiteralPath (Join-Path $qpdfBin 'qpdf30.dll'))) {
    throw 'Run scripts/fetch_dlls.ps1 first.'
}
Copy-Item -LiteralPath $pdfium -Destination $dist
if (-not (Test-Path -LiteralPath (Join-Path $ocr 'tesseract50.dll')) -or
    -not (Test-Path -LiteralPath (Join-Path $data 'eng.traineddata'))) {
    throw 'Run scripts/fetch_dlls.ps1 to get the OCR runtime.'
}
Get-ChildItem -LiteralPath $ocr -File -Filter '*.dll' | Copy-Item -Destination $dist
$ocrData = Join-Path $dist 'tessdata'
New-Item -ItemType Directory -Force $ocrData | Out-Null
Get-ChildItem -LiteralPath $data -File | Copy-Item -Destination $ocrData
Get-ChildItem -LiteralPath $qpdfBin -File |
    Where-Object { $_.Extension -eq '.dll' -or $_.Name -eq 'qpdf.exe' } |
    Copy-Item -Destination $dist
$licenseDir = Join-Path $dist 'licenses'
$pdfiumNotices = Join-Path $licenseDir 'pdfium'
New-Item -ItemType Directory -Force -Path $licenseDir,$pdfiumNotices | Out-Null
Copy-Item -LiteralPath (Join-Path $port 'LICENSE-MIT'),(Join-Path $port 'LICENSE-APACHE') -Destination $licenseDir
Copy-Item -LiteralPath (Join-Path $port 'deps/pdfium/LICENSE') -Destination (Join-Path $pdfiumNotices 'LICENSE-binaries.txt')
Get-ChildItem -LiteralPath (Join-Path $port 'deps/pdfium/licenses') -File | Copy-Item -Destination $pdfiumNotices
Get-ChildItem -LiteralPath (Join-Path $port 'deps/notices') -File | Copy-Item -Destination $licenseDir
Copy-Item -LiteralPath (Join-Path $port 'ATTRIBUTION.md'),(Join-Path $port 'NOTICE') -Destination $licenseDir
Copy-Item -LiteralPath (Join-Path $port 'src/desktop/art/LICENSE-lucide.txt') -Destination $licenseDir
Copy-Item -LiteralPath (Join-Path $port 'deps/fonts/OFL-Inter.txt') -Destination $licenseDir
Copy-Item -LiteralPath (Join-Path $port 'README.md'),(Join-Path $port 'PARITY.md') -Destination $dist
if (-not (Test-Path -LiteralPath (Join-Path $dist 'portable.txt'))) {
    New-Item -ItemType File -Path (Join-Path $dist 'portable.txt') | Out-Null
}

$common = @('-Px86_64','-Twin64','-O2',"-FE$dist","-FU$build",
    "-Fu$port/src/core","-Fu$port/src/automation","-Fu$port/src/desktop")
if ($HeapTrace) { $common += @('-gh', '-gl', '-Cr', '-Co', '-Ci', '-Ct', '-dPAS_PORT_HEAP') }
else { $common += '-Xs' }
$lcl = @(
    "-Fu$LazarusDir/lcl/units/$target"
    "-Fu$LazarusDir/lcl/units/$target/win32"
    "-Fu$LazarusDir/components/lazutils/lib/$target"
    "-Fu$LazarusDir/packager/units/$target"
)

function Build-Program([string] $Source, [string] $Name, [string[]] $Extra = @()) {
    & $compiler @common @Extra "-o$Name.exe" (Join-Path $port $Source)
    if ($LASTEXITCODE -ne 0) { throw "Free Pascal failed to build $Name" }
}

$cli = 'src/cli/pdfcraft_pas_cli.lpr'
$gui = 'src/desktop/pdfcraft_pas.lpr'
& (Join-Path $PSScriptRoot 'make_resources.ps1') -Compiler $compiler
Build-Program $cli 'pdfcraft-pas-cli'
Build-Program $gui 'pdfcraft-pas' ($lcl + @('-WG', '-dPAS_PORT_RESOURCES'))
if ($Tests) {
    if (-not (Test-Path -LiteralPath (Join-Path $port 'tests/core_tests.lpr') -PathType Leaf) -or
        -not (Test-Path -LiteralPath (Join-Path $repo 'crates/ui-egui/tests/data/form.pdf') -PathType Leaf)) {
        throw '-Tests requires the local integration tests and the original PdfCraft fixtures. Run build.ps1 without -Tests in the source-only checkout.'
    }
    $runner = Join-Path $build 'test-bin'
    $runnerData = Join-Path $runner 'tessdata'
    New-Item -ItemType Directory -Force -Path $runner,$runnerData | Out-Null
    Get-ChildItem -LiteralPath $dist -File -Filter '*.dll' | Copy-Item -Destination $runner
    Copy-Item -LiteralPath (Join-Path $dist 'qpdf.exe') -Destination $runner
    Get-ChildItem -LiteralPath $ocrData -File | Copy-Item -Destination $runnerData
    Build-Program 'tests/core_tests.lpr' 'core-tests' @("-FE$runner")
    & (Join-Path $runner 'core-tests.exe') $repo (Join-Path $build 'tests')
    if ($LASTEXITCODE -ne 0) { throw 'The core integration tests failed' }
}
if ($Zip) {
    if ($HeapTrace) { throw 'Create the portable archive from a release build.' }
    $files = Get-ChildItem -LiteralPath $dist | Where-Object {
        $_.Name -in 'pdfcraft-pas.exe','pdfcraft-pas-cli.exe','portable.txt','qpdf.exe','licenses','tessdata','README.md','PARITY.md' -or
            $_.Extension -eq '.dll'
    }
    Compress-Archive -LiteralPath $files.FullName -DestinationPath (Join-Path $port 'build/pdfcraft-pas-win-x64.zip') -Force
}
