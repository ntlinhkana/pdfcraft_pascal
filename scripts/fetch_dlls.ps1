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

$vc = Join-Path $port 'deps/vcrt'
$vcHashes = [ordered]@{
    'msvcp140.dll' = '59D325227321D52B9A523EA401CE6787A5D59F78229A0FF3A6F124E5D3445685'
    'vcruntime140.dll' = 'EB1EE979BF02324712346E5BDBFC59C785388BC50D18CC2688AAE4B0734915A0'
    'vcruntime140_1.dll' = 'A14B4A42A2C6DF04D6D53A8340816023D953406F7F3D94996C7CAB30C414FF63'
}

function Restore-VisualCppRuntime {
    $missing = @($vcHashes.Keys | Where-Object {
        $file = Join-Path $vc $_
        -not (Test-Path -LiteralPath $file -PathType Leaf) -or
            (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $vcHashes[$_]
    })
    if ($missing.Count -eq 0) { return }

    $bundleHash = '9C02C9ED120F671B900E6B9471D890E3B2414117A7E53F4AE2E855466FA2B7C9'
    $bundleUrl = 'https://download.visualstudio.microsoft.com/download/pr/78d061c5-9ef3-42ab-98ed-3309d1095dc4/' +
        "$bundleHash/VC_redist.x64.exe"
    $bundle = Get-PinnedFile $bundleUrl 'vc_redist-14.52.37029-x64.exe' $bundleHash
    $work = Join-Path $downloads ('vcrt-extract-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $work | Out-Null
    try {
        # The signed bundle's attached CAB starts after the Burn stub and its
        # signature. Entry a4 is the x64 minimum runtime CAB. These offsets and
        # entry identifiers apply to the exact archive verified above.
        $cabPath = Join-Path $work 'attached.cab'
        $cabLength = 18223522
        $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($bundle))
        try {
            $reader.BaseStream.Position = 629952
            $cab = $reader.ReadBytes($cabLength)
        } finally { $reader.Dispose() }
        if ($cab.Length -ne $cabLength -or [Text.Encoding]::ASCII.GetString($cab, 0, 4) -ne 'MSCF' -or
            [BitConverter]::ToUInt32($cab, 8) -ne $cabLength) {
            throw 'Could not locate the CAB in the pinned Microsoft redistributable'
        }
        [IO.File]::WriteAllBytes($cabPath, $cab)
        $expand = Join-Path $env:SystemRoot 'System32/expand.exe'
        & $expand '-F:a4' $cabPath $work | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'Could not extract the Microsoft x64 runtime CAB' }
        foreach ($name in $vcHashes.Keys) {
            $member = $name + '_amd64'
            & $expand "-F:$member" (Join-Path $work 'a4') $work | Out-Null
            if ($LASTEXITCODE -ne 0 -or
                (Get-FileHash -LiteralPath (Join-Path $work $member) -Algorithm SHA256).Hash -ne $vcHashes[$name]) {
                throw "Could not verify the extracted Microsoft runtime file $name"
            }
        }
        New-Item -ItemType Directory -Force -Path $vc | Out-Null
        foreach ($name in $vcHashes.Keys) {
            Move-Item -LiteralPath (Join-Path $work ($name + '_amd64')) -Destination (Join-Path $vc $name) -Force
        }
    } finally {
        Get-ChildItem -LiteralPath $work -File | Remove-Item -Force
        Remove-Item -LiteralPath $work
    }
}

Restore-VisualCppRuntime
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
    $qpdf = Get-PinnedFile 'https://github.com/qpdf/qpdf/releases/download/v12.4.2/qpdf-12.4.2-msvc64.zip' 'qpdf-12.4.2-msvc64.zip' 'db87077e683630c1217e0e8f9a20a9749d952ab676e881c3689187763a5de25d'
    $pdfiumDir = Join-Path $port 'deps/pdfium'
    $qpdfDir = Join-Path $port 'deps/qpdf'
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
