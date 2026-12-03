[CmdletBinding()]
param(
    [string] $LazarusDir = 'C:\lazarus',
    [switch] $HeapTrace,
    [switch] $Tests,
    [switch] $Zip,
    [string] $OutputDirectory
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
$mode = if ($HeapTrace) { 'heap' } else { 'release' }
if ($OutputDirectory) { $dist = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory) }
$build = Join-Path $port "build/$mode-mupdf"
New-Item -ItemType Directory -Force -Path $dist,$build | Out-Null
$ocr = Join-Path $port 'deps/tesseract/x64'
$data = Join-Path $port 'deps/tessdata'
$repo = Split-Path -Parent $port
if (-not (Test-Path -LiteralPath (Join-Path $ocr 'tesseract50.dll')) -or
    -not (Test-Path -LiteralPath (Join-Path $data 'eng.traineddata'))) {
    throw 'Run scripts/fetch_dlls.ps1 to get the OCR runtime.'
}
& (Join-Path $PSScriptRoot 'build_mupdf.ps1') -OutputDirectory $dist
$oldFiles = @('pdfium.dll','qpdf30.dll','qpdf.exe','fix-qdf.exe','zlib-flate.exe','core-tests.exe',
    'concrt140.dll','msvcp140_1.dll','msvcp140_2.dll','msvcp140_atomic_wait.dll','msvcp140_codecvt_ids.dll')
foreach ($name in $oldFiles) {
    $stale = Join-Path $dist $name
    if (Test-Path -LiteralPath $stale -PathType Leaf) { Remove-Item -LiteralPath $stale }
}
$vcFiles = @('msvcp140.dll','vcruntime140.dll','vcruntime140_1.dll')
$vc = Join-Path $port 'deps/vcrt'
if (@($vcFiles | Where-Object { -not (Test-Path -LiteralPath (Join-Path $vc $_) -PathType Leaf) }).Count) {
    & (Join-Path $PSScriptRoot 'fetch_dlls.ps1') -RedistributableOnly
}
foreach ($name in $vcFiles) { Copy-Item -LiteralPath (Join-Path $vc $name) -Destination $dist }
$ocrFiles = @('tesseract50.dll','leptonica-1.82.0.dll')
foreach ($name in $ocrFiles) { Copy-Item -LiteralPath (Join-Path $ocr $name) -Destination $dist }
$ocrData = Join-Path $dist 'tessdata'
New-Item -ItemType Directory -Force $ocrData | Out-Null
Get-ChildItem -LiteralPath $data -File | Copy-Item -Destination $ocrData
$licenseDir = Join-Path $dist 'licenses'
New-Item -ItemType Directory -Force -Path $licenseDir | Out-Null
Copy-Item -LiteralPath (Join-Path $port 'LICENSE-MIT'),(Join-Path $port 'LICENSE-APACHE') -Destination $licenseDir
foreach ($name in 'tesseract-LICENSE.txt','leptonica-LICENSE.txt') {
    Copy-Item -LiteralPath (Join-Path $port "deps/notices/$name") -Destination $licenseDir
}
Copy-Item -LiteralPath (Join-Path $port 'ATTRIBUTION.md'),(Join-Path $port 'NOTICE') -Destination $licenseDir
Copy-Item -LiteralPath (Join-Path $port 'src/desktop/art/LICENSE-lucide.txt') -Destination $licenseDir
Copy-Item -LiteralPath (Join-Path $port 'deps/fonts/OFL-Inter.txt') -Destination $licenseDir
Copy-Item -LiteralPath (Join-Path $port 'README.md'),(Join-Path $port 'PARITY.md') -Destination $dist
& (Join-Path $PSScriptRoot 'fetch_scan_worker.ps1') -Destination (Join-Path $dist 'scan-runtime')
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
Build-Program $cli 'pdfcraft-pas-cli' @('-dPAS_PORT_RESOURCES')
Build-Program $gui 'pdfcraft-pas' ($lcl + @('-WG', '-dPAS_PORT_RESOURCES'))
if ($Tests) {
    if (-not (Test-Path -LiteralPath (Join-Path $port 'tests/core_tests.lpr') -PathType Leaf) -or
        -not (Test-Path -LiteralPath (Join-Path $repo 'crates/ui-egui/tests/data/form.pdf') -PathType Leaf)) {
        throw '-Tests requires the local integration tests and the original PdfCraft fixtures. Run build.ps1 without -Tests in the source-only checkout.'
    }
    $runner = Join-Path $build 'test-bin'
    $runnerData = Join-Path $runner 'tessdata'
    New-Item -ItemType Directory -Force -Path $runner,$runnerData | Out-Null
    foreach ($name in ($ocrFiles + $vcFiles + @('pdfcraft_mupdf.dll','pdfcraft-pas-cli.exe'))) {
        Copy-Item -LiteralPath (Join-Path $dist $name) -Destination $runner
    }
    Get-ChildItem -LiteralPath $ocrData -File | Copy-Item -Destination $runnerData
    Build-Program 'tests/core_tests.lpr' 'core-tests' @("-FE$runner")
    & (Join-Path $runner 'core-tests.exe') $repo (Join-Path $build 'tests')
    if ($LASTEXITCODE -ne 0) { throw 'The core integration tests failed' }
}
if ($Zip) {
    if ($HeapTrace) { throw 'Create the portable archive from a release build.' }
    $files = @('pdfcraft-pas.exe','pdfcraft-pas-cli.exe','pdfcraft_mupdf.dll','portable.txt','tessdata',
        'scan-runtime','README.md','PARITY.md') + $ocrFiles + $vcFiles
    $files = @($files | ForEach-Object { Join-Path $dist $_ })
    $files += @(Get-ChildItem -LiteralPath $licenseDir | Where-Object {
        $_.Name -in 'mupdf','LICENSE-MIT','LICENSE-APACHE','ATTRIBUTION.md','NOTICE',
            'tesseract-LICENSE.txt','leptonica-LICENSE.txt','LICENSE-lucide.txt','OFL-Inter.txt'
    } | ForEach-Object FullName)
    $archive = Join-Path $port 'build/pdfcraft-pas-win-x64.zip'
    if (Test-Path -LiteralPath $archive -PathType Leaf) { Remove-Item -LiteralPath $archive }
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zipFile = [IO.Compression.ZipFile]::Open($archive, [IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($file in $files) {
            $items = @(Get-Item -LiteralPath $file)
            if ($items[0].PSIsContainer) { $items = @(Get-ChildItem -LiteralPath $file -Recurse -File) }
            foreach ($item in $items) {
                $entry = $item.FullName.Substring($dist.TrimEnd('\','/').Length + 1).Replace('\','/')
                [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zipFile, $item.FullName, $entry,
                    [IO.Compression.CompressionLevel]::Optimal) | Out-Null
            }
        }
    } finally { $zipFile.Dispose() }
}
