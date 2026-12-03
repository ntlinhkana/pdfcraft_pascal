[CmdletBinding()]
param(
    [string] $OutputDirectory,
    [string] $SevenZip,
    [ValidateRange(1, 32)][int] $Jobs = 8
)

$ErrorActionPreference = 'Stop'
$port = Split-Path -Parent $PSScriptRoot
$work = Join-Path $port 'build/mupdf'
$downloads = Join-Path $work 'downloads'
if (!$OutputDirectory) { $OutputDirectory = Join-Path $work 'bin' }
New-Item -ItemType Directory -Force -Path $downloads,$OutputDirectory | Out-Null
$OutputDirectory = (Resolve-Path -LiteralPath $OutputDirectory).Path

$muVersion = '1.28.7'
$muSource = "https://mupdf.com/downloads/archive/mupdf-$muVersion-source.tar.gz"
$muHash = '4052527C5064DC15033F8C2D842665AFD409BE520C9F52945EF703E5DEC9D3EA'
$gccVersion = '2.11.0'
$gccFile = "w64devkit-x64-$gccVersion.7z.exe"
$gccSource = "https://github.com/skeeto/w64devkit/releases/download/v$gccVersion/$gccFile"
$gccHash = '54C2BB9962E8A30C8270E34C5EFC3D5FEE579F53087FA7D435B95FBBA2AF7B2B'

function Get-PinnedArchive([string] $Uri, [string] $Name, [string] $Hash) {
    $archive = Join-Path $downloads $Name
    if (!(Test-Path -LiteralPath $archive -PathType Leaf)) {
        $pending = $archive + '.partial'
        & curl.exe --fail --silent --show-error --location --retry 2 --max-time 300 --output $pending $Uri
        if ($LASTEXITCODE -ne 0) { throw "Could not download $Uri" }
        if ((Get-FileHash -LiteralPath $pending -Algorithm SHA256).Hash -ne $Hash) {
            throw "SHA-256 mismatch for $pending"
        }
        Move-Item -LiteralPath $pending -Destination $archive
    }
    if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ne $Hash) {
        throw "SHA-256 mismatch for $archive"
    }
    return $archive
}

$srcArchive = Get-PinnedArchive $muSource "mupdf-$muVersion-source.tar.gz" $muHash
$toolArchive = Get-PinnedArchive $gccSource $gccFile $gccHash
$mupdf = Join-Path $work "mupdf-$muVersion-source"
$toolBin = Join-Path $work 'w64devkit/bin'
$compiler = Join-Path $toolBin 'gcc.exe'
$make = Join-Path $toolBin 'make.exe'
$patchTool = Join-Path $toolBin 'patch.exe'
$patches = @('jbig2-intermediate-regions.patch', 'alpha-transfer-outside-form.patch') |
    ForEach-Object { Join-Path $port "src/native/patches/$_" }

function Test-MuPdfPatch([string] $Patch, [string] $Direction) {
    # An unapplied patch is expected to fail the reverse dry run.
    $ErrorActionPreference = 'Continue'
    & $patchTool --dry-run $Direction -p1 -i $Patch 2>$null | Out-Null
    return $LASTEXITCODE -eq 0
}

if (!(Test-Path -LiteralPath (Join-Path $mupdf 'Makefile') -PathType Leaf)) {
    & tar.exe -xf $srcArchive -C $work
    if ($LASTEXITCODE -ne 0) { throw "Could not extract $srcArchive" }
}
if (!(Test-Path -LiteralPath $compiler -PathType Leaf)) {
    if (!$SevenZip) {
        $SevenZip = (Get-Command 7z.exe -ErrorAction SilentlyContinue).Source
        if (!$SevenZip) { $SevenZip = Join-Path $env:ProgramFiles '7-Zip/7z.exe' }
    }
    if (!(Test-Path -LiteralPath $SevenZip -PathType Leaf)) {
        throw 'Install 7-Zip or pass its 7z.exe path with -SevenZip to unpack the pinned compiler.'
    }
    & $SevenZip x "-o$work" $toolArchive -y
    if ($LASTEXITCODE -ne 0) { throw "Could not extract $toolArchive" }
}

# Embed the upstream fallback fonts in read-only PE sections, bypassing the
# Linux-specific objcopy rule. Keep the baseline Windows x64 CPU target.
$fontRule = 'OBJCOPY_CMD=$(QUIET_OBJCOPY) $(MKTGTDIR) ; objcopy -I binary -O pe-x86-64 -B i386:x86-64 --rename-section .data=.rdata,alloc,load,readonly,data,contents $< $@'
$flags = @(
    "-j$Jobs", 'OS=Windows_NT', 'build=release', 'build_prefix=bridge-',
    'html=no', 'xps=no', 'svg=no', 'extract=no', 'mujs=no',
    'HAVE_GLUT=no', 'HAVE_X11=no', 'HAVE_LIBCRYPTO=no', 'HAVE_OBJCOPY=yes',
    $fontRule, 'XCFLAGS=-DARCH_HAS_SSE=0 -DFZ_ENABLE_HYPHEN=0'
)
$sourceFiles = @(Get-ChildItem -LiteralPath (Join-Path $port 'src/native') -Filter '*.c' -File |
    Sort-Object Name | ForEach-Object FullName)
if ($sourceFiles.Count -eq 0) { throw 'The MuPDF bridge C sources are missing' }
$libDir = Join-Path $mupdf 'build/bridge-release'
$dll = Join-Path $OutputDirectory 'pdfcraft_mupdf.dll'
$link = @(
    '-std=c11', '-O2', '-Wall', '-Wextra', '-Werror', '-DPCM_BUILD_DLL',
    '-shared', '-static', '-static-libgcc',
    '-Wl,--gc-sections,--exclude-all-symbols,--no-insert-timestamp',
    '-Wl,--image-base,0x180000000,--dynamicbase', "-I$mupdf/include"
) + $sourceFiles + @(
    (Join-Path $libDir 'libmupdf.a'), (Join-Path $libDir 'libmupdf-third.a'), '-o', $dll
)
$previousPath = $env:Path
Push-Location -LiteralPath $mupdf
try {
    $env:Path = $toolBin + ';' + $previousPath
    foreach ($patch in $patches) {
        if (Test-MuPdfPatch $patch '-R') { continue }
        $name = Split-Path -Leaf $patch
        if (!(Test-MuPdfPatch $patch '-N')) { throw "The cached MuPDF source does not match $name." }
        & $patchTool -N -p1 -i $patch
        if ($LASTEXITCODE -ne 0) { throw "Could not apply $name." }
    }
    & $make @flags libs
    if ($LASTEXITCODE -ne 0) { throw 'MuPDF static library build failed' }
    & $compiler @link
    if ($LASTEXITCODE -ne 0) { throw 'PdfCraft MuPDF bridge link failed' }
} finally {
    $env:Path = $previousPath
    Pop-Location
}

$licenses = Join-Path $OutputDirectory 'licenses/mupdf'
New-Item -ItemType Directory -Force -Path $licenses | Out-Null
$notices = [ordered]@{
    'MuPDF-COPYING.txt' = 'COPYING'
    'MuPDF-README.txt' = 'README'
    'MuPDF-CONTRIBUTORS.txt' = 'CONTRIBUTORS'
    'Brotli-LICENSE.txt' = 'thirdparty/brotli/LICENSE'
    'FreeType-LICENSE.txt' = 'thirdparty/freetype/LICENSE.TXT'
    'FreeType-FTL.txt' = 'thirdparty/freetype/docs/FTL.TXT'
    'jbig2dec-COPYING.txt' = 'thirdparty/jbig2dec/COPYING'
    'jbig2dec-LICENSE.txt' = 'thirdparty/jbig2dec/LICENSE'
    'Little-CMS-LICENSE.txt' = 'thirdparty/lcms2/LICENSE'
    'Independent-JPEG-Group.txt' = 'thirdparty/libjpeg/README'
    'OpenJPEG-LICENSE.txt' = 'thirdparty/openjpeg/LICENSE'
    'zlib-LICENSE.txt' = 'thirdparty/zlib/LICENSE'
    'Droid-NOTICE.txt' = 'resources/fonts/droid/NOTICE'
    'Source-Han-LICENSE.txt' = 'resources/fonts/han/LICENSE.txt'
    'Noto-COPYING.txt' = 'resources/fonts/noto/COPYING'
    'SIL-OFL.txt' = 'resources/fonts/sil/OFL.txt'
    'URW-OFL.txt' = 'resources/fonts/urw/OFL.txt'
}
foreach ($name in $notices.Keys) {
    Copy-Item -LiteralPath (Join-Path $mupdf $notices[$name]) -Destination (Join-Path $licenses $name)
}
Copy-Item -LiteralPath $patches -Destination $licenses
@"
MuPDF $muVersion
Copyright (c) 2006-2026 Artifex Software, Inc.
SPDX-License-Identifier: AGPL-3.0-or-later

Pinned MuPDF source archive
$muSource
SHA-256 $muHash

The jbig2-intermediate-regions.patch preserves intermediate generic and
halftone regions in the bundled JBIG2 decoder for refinement.
The alpha-transfer-outside-form.patch preserves the opacity produced by
a soft mask's transfer function outside the mask's form bounds.
Both patches are included here and applied by scripts/build_mupdf.ps1
in the PdfCraft-Pas source.
https://github.com/ntlinhkana/pdfcraft_pascal

This software is based in part on the work of the Independent JPEG Group.
"@ | Set-Content -LiteralPath (Join-Path $licenses 'SOURCE.txt') -Encoding utf8
Get-FileHash -LiteralPath $dll -Algorithm SHA256
