[CmdletBinding()]
param([string] $Archive, [string] $Python = 'python')

$ErrorActionPreference = 'Stop'
$port = Split-Path -Parent $PSScriptRoot
$work = Join-Path $port 'build/icon-atlas'
$art = Join-Path $port 'src/desktop/art'
New-Item -ItemType Directory -Force -Path $work,$art | Out-Null
if (-not $Archive) {
    $Archive = Join-Path $work 'lucide-0.468.0.zip'
    if (-not (Test-Path -LiteralPath $Archive)) {
        Invoke-WebRequest -UseBasicParsing -Uri 'https://codeload.github.com/lucide-icons/lucide/zip/refs/tags/0.468.0' -OutFile $Archive
    }
}
if ((Get-FileHash -LiteralPath $Archive -Algorithm SHA256).Hash -ne 'f824ec7ff7a798c5a449b921f9d2424a5fc231e50cf1a0fd69e7320da79da816') {
    throw 'The Lucide archive did not match its pinned SHA-256'
}

# Cell order is the icon number in pcchrome.pas. Each cell has a 72-pixel alpha mask.
$names = @('house','folder-open','file-text','save','printer','info','search','panel-left',
    'plus','x','chevron-up','chevron-down','zoom-in','zoom-out','minimize-2','rotate-cw',
    'maximize','files','bookmark','message-square-text','text-cursor-input','layers','paperclip',
    'moon','sun','grid-2x2','scan-text','file-pen-line','pen-line','shield-check','badge-check',
    'file-output','mouse-pointer-2','hand','highlighter','link-2','file-plus-2','file-down',
    'git-compare','accessibility','signature','stamp','settings-2','columns-2')

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
Add-Type -AssemblyName System.Drawing
$zip = [IO.Compression.ZipFile]::OpenRead((Resolve-Path -LiteralPath $Archive).Path)
$icons = [Text.StringBuilder]::new()
$rows = [int][Math]::Ceiling($names.Count / 8.0)
$null = $icons.Append('<svg xmlns="http://www.w3.org/2000/svg" width="576" height="' +
    ($rows * 72) + '" viewBox="0 0 192 ' + ($rows * 24) + '">')
try {
    for ($i = 0; $i -lt $names.Count; $i++) {
        $name = $names[$i]
        $entry = $zip.GetEntry("lucide-0.468.0/icons/$name.svg")
        if (-not $entry) { throw "The archive is missing icon $name" }
        $reader = [IO.StreamReader]::new($entry.Open())
        try {
            $x = ($i % 8) * 24
            $y = [int][Math]::Floor($i / 8) * 24
            $svg = $reader.ReadToEnd().Replace('<svg', ('<svg x="' + $x + '" y="' + $y + '"')).
                Replace('stroke-width="2"', 'stroke-width="1.75"')
            $null = $icons.Append($svg)
        }
        finally { $reader.Dispose() }
    }
    [IO.Compression.ZipFileExtensions]::ExtractToFile($zip.GetEntry('lucide-0.468.0/LICENSE'),
        (Join-Path $art 'LICENSE-lucide.txt'), $true)
}
finally { $zip.Dispose() }
$null = $icons.Append('</svg>')
$wheel = Join-Path $work 'resvg_py-0.5.0-cp310-abi3-win_amd64.whl'
if (-not (Test-Path -LiteralPath $wheel)) {
    Invoke-WebRequest -UseBasicParsing -Uri ('https://files.pythonhosted.org/packages/fe/53/' +
        'aa8f92ce6eb2f97095d8b6359a1613c5a5ee0aa9b1a33434df9294362979/' +
        'resvg_py-0.5.0-cp310-abi3-win_amd64.whl') -OutFile $wheel
}
if ((Get-FileHash -LiteralPath $wheel -Algorithm SHA256).Hash -ne '1f6b8956c4143dbfe107bcd35799d0dfd778a40a8cd537893c0bf489898a6c3c') {
    throw 'The rasterizer wheel did not match its pinned SHA-256'
}
$pythonModules = Join-Path $work 'resvg'
[IO.Compression.ZipFile]::ExtractToDirectory($wheel, $pythonModules, $true)
$sheet = Join-Path $work 'atlas.svg'
$shot = Join-Path $work 'atlas.png'
[IO.File]::WriteAllText($sheet, $icons.ToString())
& $Python -c 'import sys; from pathlib import Path; sys.path.insert(0, sys.argv[1]); import resvg_py; Path(sys.argv[3]).write_bytes(resvg_py.svg_to_bytes(svg_path=sys.argv[2], skip_system_fonts=True))' $pythonModules $sheet $shot
if ($LASTEXITCODE -ne 0) { throw 'Could not rasterize the icon atlas' }
$png = [Drawing.Bitmap]::new($shot)
try {
    $size = [Drawing.Rectangle]::new(0, 0, 8 * 72, $rows * 72)
    $trim = $png.Clone($size, [Drawing.Imaging.PixelFormat]::Format32bppArgb)
    try {
        if ($trim.GetPixel(0, 0).A -ne 0) { throw 'The icon atlas must have a transparent background' }
        for ($i = 0; $i -lt $names.Count; $i++) {
            $originX = ($i % 8) * 72
            $originY = [int][Math]::Floor($i / 8) * 72
            $present = $false
            for ($y = 6; $y -lt 66 -and -not $present; $y += 2) {
                for ($x = 6; $x -lt 66 -and -not $present; $x += 2) {
                    $present = $trim.GetPixel($originX + $x, $originY + $y).A -gt 100
                }
            }
            if (-not $present) { throw "Empty icon cell for $($names[$i])" }
        }
        $trim.Save((Join-Path $art 'workbench-icons.png'), [Drawing.Imaging.ImageFormat]::Png)
    }
    finally { $trim.Dispose() }
}
finally { $png.Dispose() }
