[CmdletBinding()]
param([Parameter(Mandatory)][string] $Compiler)

$ErrorActionPreference = 'Stop'
$port = Split-Path -Parent $PSScriptRoot
$target = Join-Path $port 'build/windows'
New-Item -ItemType Directory -Force $target | Out-Null
Add-Type -AssemblyName System.Drawing

# Draw a plain document icon for this port.
$icon = Join-Path $target 'pdfcraft-pas.ico'
$bytes = [IO.MemoryStream]::new()
$binary = [IO.BinaryWriter]::new($bytes)
$pngs = [Collections.Generic.List[byte[]]]::new()
$sizes = @(16, 24, 32, 48, 64, 128, 256)
try {
    foreach ($size in $sizes) {
        $bmp = [Drawing.Bitmap]::new($size, $size)
        $g = [Drawing.Graphics]::FromImage($bmp)
        $stream = [IO.MemoryStream]::new()
        $blue = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(255, 31, 88, 165))
        $white = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(255, 248, 251, 255))
        $fold = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(255, 169, 202, 247))
        try {
            $g.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
            $scale = [single]($size / 64)
            $g.ScaleTransform($scale, $scale)
            $g.FillEllipse($blue, 1, 1, 62, 62)
            $g.FillPolygon($white, [Drawing.Point[]]@(
                [Drawing.Point]::new(19, 12), [Drawing.Point]::new(36, 12),
                [Drawing.Point]::new(46, 22), [Drawing.Point]::new(46, 51), [Drawing.Point]::new(19, 51)))
            $g.FillPolygon($fold, [Drawing.Point[]]@(
                [Drawing.Point]::new(36, 12), [Drawing.Point]::new(46, 22), [Drawing.Point]::new(36, 22)))
            $g.FillRectangle($blue, 24, 28, 16, 3)
            $g.FillRectangle($blue, 24, 35, 16, 3)
            $g.FillRectangle($blue, 24, 42, 10, 3)
            $bmp.Save($stream, [Drawing.Imaging.ImageFormat]::Png)
            $pngs.Add($stream.ToArray())
        }
        finally {
            $fold.Dispose()
            $white.Dispose()
            $blue.Dispose()
            $stream.Dispose()
            $g.Dispose()
            $bmp.Dispose()
        }
    }
    $binary.Write([uint16]0)
    $binary.Write([uint16]1)
    $binary.Write([uint16]$sizes.Count)
    $offset = 6 + 16 * $sizes.Count
    for ($i = 0; $i -lt $sizes.Count; $i++) {
        $side = [byte]($sizes[$i] -band 255)
        $binary.Write($side)
        $binary.Write($side)
        $binary.Write([byte]0)
        $binary.Write([byte]0)
        $binary.Write([uint16]1)
        $binary.Write([uint16]32)
        $binary.Write([uint32]$pngs[$i].Length)
        $binary.Write([uint32]$offset)
        $offset += $pngs[$i].Length
    }
    foreach ($png in $pngs) { $binary.Write([byte[]]$png) }
    $binary.Flush()
    [IO.File]::WriteAllBytes($icon, $bytes.ToArray())
}
finally {
    $binary.Dispose()
    $bytes.Dispose()
}

Copy-Item -LiteralPath (Join-Path $port 'src/desktop/pdfcraft-pas.manifest') -Destination $target
Copy-Item -LiteralPath (Join-Path $port 'src/desktop/art/workbench-icons.png') -Destination $target
$fonts = Join-Path $port 'deps/fonts'
if (-not (Test-Path -LiteralPath (Join-Path $fonts 'Inter-Regular.ttf') -PathType Leaf)) {
    throw 'Run scripts/fetch_dlls.ps1 first to get the Inter fonts.'
}
Copy-Item -LiteralPath (Join-Path $fonts 'Inter-Regular.ttf'),(Join-Path $fonts 'Inter-Medium.ttf'),
    (Join-Path $fonts 'Inter-SemiBold.ttf') -Destination $target
$rc = Join-Path $target 'pdfcraft-pas.rc'
[IO.File]::WriteAllLines($rc, @('1 24 "pdfcraft-pas.manifest"', '1 ICON "pdfcraft-pas.ico"',
    'PDFCRAFT_ICON_ATLAS RCDATA "workbench-icons.png"', 'INTER_REGULAR RCDATA "Inter-Regular.ttf"',
    'INTER_MEDIUM RCDATA "Inter-Medium.ttf"', 'INTER_SEMIBOLD RCDATA "Inter-SemiBold.ttf"'))
$cli = Join-Path $target 'pdfcraft-cli-manifest.rc'
[IO.File]::WriteAllLines($cli, @('1 24 "pdfcraft-pas.manifest"'))
$fpcres = Join-Path (Split-Path -Parent $Compiler) 'fpcres.exe'
Push-Location -LiteralPath $target
try {
    & $fpcres -of res -o 'pdfcraft-pas.res' 'pdfcraft-pas.rc'
    if ($LASTEXITCODE -ne 0) { throw 'Could not build the Windows application resources' }
    & $fpcres -of res -o 'pdfcraft-cli-manifest.res' 'pdfcraft-cli-manifest.rc'
    if ($LASTEXITCODE -ne 0) { throw 'Could not compile the Windows CLI manifest' }
    & $fpcres -a x86_64 -of coff -o 'pdfcraft-cli-manifest.obj' 'pdfcraft-cli-manifest.res'
    if ($LASTEXITCODE -ne 0) { throw 'Could not build the Windows CLI manifest' }
}
finally { Pop-Location }
