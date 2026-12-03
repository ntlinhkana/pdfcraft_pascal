[CmdletBinding()]
param([switch] $LegacyQa, [switch] $RedistributableOnly)

$ErrorActionPreference = 'Stop'
$port = Split-Path -Parent $PSScriptRoot
$downloads = Join-Path $port 'deps/downloads'
New-Item -ItemType Directory -Force $downloads | Out-Null

function Get-PinnedFile([string] $Url, [string] $Name, [string] $Sha256) {
    $file = Join-Path $downloads $Name
    if (-not (Test-Path -LiteralPath $file) -or
        (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $Sha256) {
        Write-Host "Downloading $Name"
        Invoke-WebRequest -UseBasicParsing -Uri $Url -OutFile "$file.part"
        if ((Get-FileHash -LiteralPath "$file.part" -Algorithm SHA256).Hash -ne $Sha256) {
            throw "SHA-256 verification failed for $Name"
        }
        Move-Item -LiteralPath "$file.part" -Destination $file -Force
    }
    return $file
}

$qpdf = Get-PinnedFile 'https://github.com/qpdf/qpdf/releases/download/v12.4.2/qpdf-12.4.2-msvc64.zip' 'qpdf-12.4.2-msvc64.zip' 'db87077e683630c1217e0e8f9a20a9749d952ab676e881c3689187763a5de25d'
$qpdfDir = Join-Path $port 'deps/qpdf'
$vc = Join-Path $port 'deps/vcrt'
New-Item -ItemType Directory -Force -Path $vc | Out-Null
Add-Type -AssemblyName System.IO.Compression.FileSystem
$runtimeArchive = [IO.Compression.ZipFile]::OpenRead($qpdf)
try {
    foreach ($name in 'msvcp140.dll','vcruntime140.dll','vcruntime140_1.dll') {
        $entry = $runtimeArchive.GetEntry("qpdf-12.4.2-msvc64/bin/$name")
        if ($null -eq $entry) { throw "Could not locate $name in the pinned runtime distribution" }
        [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, (Join-Path $vc $name), $true)
    }
} finally { $runtimeArchive.Dispose() }
if ($RedistributableOnly) { return }

$tesseract = Get-PinnedFile 'https://api.nuget.org/v3-flatcontainer/tesseract/5.2.0/tesseract.5.2.0.nupkg' 'tesseract-5.2.0.zip' '202d82fc7c7d8384df7da57206d5e1f456ccdabd648c46e67cdfaa3a911d4795'
$ocrModels = [ordered]@{
    ara = 'e3206d3dc87fd50c24a0fb9f01838615911d25168f4e64415244b67d2bb3e729'
    chi_sim = 'a5fcb6f0db1e1d6d8522f39db4e848f05984669172e584e8d76b6b3141e1f730'
    deu = '19d219bbb6672c869d20a9636c6816a81eb9a71796cb93ebe0cb1530e2cdb22d'
    eng = '7d4322bd2a7749724879683fc3912cb542f19906c83bcc1a52132556427170b2'
    fra = 'ced037562e8c80c13122dece28dd477d399af80911a28791a66a63ac1e3445ca'
    heb = '11f9e43ab227f786352a50f75c94c2e9906f1baba86d93276da19da7ce0904db'
    jpn = '1f5de9236d2e85f5fdf4b3c500f2d4926f8d9449f28f5394472d9e8d83b91b4d'
    jpn_vert = 'bf1e2640954691797e2dc14f38533e601b59ee37958698ae0f0b81dc6f09c71b'
    osd = '9cf5d576fcc47564f11265841e5ca839001e7e6f38ff7f7aacf46d15a96b00ff'
    spa = '6f2e04d02774a18f01bed44b1111f2cd7f3ba7ac9dc4373cd3f898a40ea6b464'
    vie = '79df64caf7bcfb2a27df5042ecb6121e196eada34da774956995747636d5bfa1'
}
$tessNotice = Get-PinnedFile 'https://raw.githubusercontent.com/tesseract-ocr/tessdata_fast/4.1.0/LICENSE' 'tessdata-fast-4.1.0-LICENSE' 'cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30'
$tessLicense = Get-PinnedFile 'https://raw.githubusercontent.com/tesseract-ocr/tesseract/5.2.0/LICENSE' 'tesseract-5.2.0-LICENSE' 'cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30'
$leptLicense = Get-PinnedFile 'https://raw.githubusercontent.com/DanBloomberg/leptonica/1.82.0/leptonica-license.txt' 'leptonica-1.82.0-LICENSE' '87829abb5bbb00b55a107365da89e9a33f86c4250169e5a1e5588505be7d5806'
$interSource = 'https://raw.githubusercontent.com/storytold/pdfcraft/7e5dc9b62657248b8ee39702f518f5aee5da2673/assets/fonts'
$interAssets = [ordered]@{
    'Inter-Regular.ttf' = '40d692fce188e4471e2b3cba937be967878f631ad3ebbbdcd587687c7ebe0c82'
    'Inter-Medium.ttf' = '97ad806f526e41546d46365bb3a393145f75b7b1568913db74549ad8b8dba872'
    'Inter-SemiBold.ttf' = '78a843fade9d4612a5567302fb595b56976eb5fcebf4fea5a5912d638bafcde3'
    'OFL-Inter.txt' = '262481e844521b326f5ecd053e59b98c8b2da78c8ee1bdbb6e8174305e54935a'
}

$tessDir = Join-Path $port 'deps/tesseract'
$tessData = Join-Path $port 'deps/tessdata'
$notices = Join-Path $port 'deps/notices'
$fonts = Join-Path $port 'deps/fonts'
New-Item -ItemType Directory -Force -Path $tessDir,$tessData,$notices,$fonts | Out-Null
foreach ($asset in $interAssets.Keys) {
    $fontFile = Get-PinnedFile "$interSource/$asset" $asset $interAssets[$asset]
    Copy-Item -LiteralPath $fontFile -Destination (Join-Path $fonts $asset)
}
if ($LegacyQa) {
    $pdfium = Get-PinnedFile 'https://github.com/bblanchon/pdfium-binaries/releases/download/chromium/8193/pdfium-win-x64.tgz' 'pdfium-8193-win-x64.tgz' '7af887b8d1644395b5b2f536c67e58c8901e6cd5d3ae78b6d1aa94e6cb92017f'
    $pdfiumDir = Join-Path $port 'deps/pdfium'
    New-Item -ItemType Directory -Force -Path $pdfiumDir,$qpdfDir | Out-Null
    & tar.exe -xf $pdfium -C $pdfiumDir
    if ($LASTEXITCODE -ne 0) { throw 'Could not unpack PDFium' }
    Expand-Archive -LiteralPath $qpdf -DestinationPath $qpdfDir -Force
}
Expand-Archive -LiteralPath $tesseract -DestinationPath $tessDir -Force
foreach ($language in $ocrModels.Keys) {
    $model = Get-PinnedFile "https://raw.githubusercontent.com/tesseract-ocr/tessdata_fast/4.1.0/$language.traineddata" `
        "tessdata-fast-4.1.0-$language" $ocrModels[$language]
    Copy-Item -LiteralPath $model -Destination (Join-Path $tessData "$language.traineddata")
}
Copy-Item -LiteralPath $tessNotice -Destination (Join-Path $tessData 'LICENSE')
Copy-Item -LiteralPath $tessLicense -Destination (Join-Path $notices 'tesseract-LICENSE.txt')
Copy-Item -LiteralPath $leptLicense -Destination (Join-Path $notices 'leptonica-LICENSE.txt')

Get-ChildItem -LiteralPath $vc,(Join-Path $tessDir 'x64') -File -Filter '*.dll' |
    Select-Object FullName,Length
