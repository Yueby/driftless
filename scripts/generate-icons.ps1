<#
.SYNOPSIS
  Generates all Driftless brand logo, Windows ICO, and Android adaptive/legacy
  icon assets from a single geometric specification (Concept S — Faceted Monogram D).

.DESCRIPTION
  Produces:
    - assets/brand/driftless-logo.svg (transparent 1024x1024 single-palette master)
    - assets/brand/driftless-logo.png (transparent 1024x1024 single-palette PNG)
    - app/windows/runner/resources/app_icon.ico (16, 24, 32, 48, 64, 128, 256 px PNG entries)
    - app/android/app/src/main/res/mipmap-anydpi-v26/ic_launcher.xml
    - app/android/app/src/main/res/drawable/ic_launcher_background.xml
    - app/android/app/src/main/res/drawable/ic_launcher_foreground.xml
    - app/android/app/src/main/res/drawable/ic_launcher_monochrome.xml
    - app/android/app/src/main/res/mipmap-{mdpi,hdpi,xhdpi,xxhdpi,xxxhdpi}/ic_launcher.png
  Optionally writes a brand preview sheet when -PreviewPath is supplied.

.EXAMPLE
  pwsh -File .\scripts\generate-icons.ps1
  pwsh -File .\scripts\generate-icons.ps1 -PreviewPath D:\Temp\brand-logo-preview.png
#>
[CmdletBinding()]
param(
    [string]$PreviewPath = ""
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

$repoRoot      = Split-Path -Parent $PSScriptRoot
$brandSvgPath  = Join-Path $repoRoot 'assets\brand\driftless-logo.svg'
$brandPngPath  = Join-Path $repoRoot 'assets\brand\driftless-logo.png'
$winIcoPath    = Join-Path $repoRoot 'app\windows\runner\resources\app_icon.ico'
$androidResDir = Join-Path $repoRoot 'app\android\app\src\main\res'

# ---------------------------------------------------------------------------
# Shared Geometric Specification (1024x1024 Transparent Master Space)
# Concept S: Faceted Monogram D — 90-deg straight stem + crisp vertical gap +
# 45-deg double-chamfered zero-radius shell.
# Uniformly scaled 9/8 (1.125x) around (512, 512) from the base S geometry for
# small, even master padding (98px T/B, 125px L/R; width 774, height 828).
# ---------------------------------------------------------------------------
$MasterSize = 1024.0
$MarkTopY   = 98.0
$MarkBotY   = 926.0
$StemCenterX  = 219.5
$ShellCenterX = 647.0

$StemPoints = @(
    @(125.0, 98.0),
    @(314.0, 98.0),
    @(314.0, 926.0),
    @(125.0, 926.0)
)

$ShellPoints = @(
    @(395.0, 98.0),
    @(633.5, 98.0),
    @(899.0, 363.5),
    @(899.0, 660.5),
    @(633.5, 926.0),
    @(395.0, 926.0),
    @(395.0, 741.5),
    @(557.0, 741.5),
    @(714.5, 584.0),
    @(714.5, 440.0),
    @(557.0, 282.5),
    @(395.0, 282.5)
)

# Brand Palette — B1 "Indigo Cobalt & Arctic Cerulean" (Single Dual-Surface Set)
# Every gradient stop clears WCAG >= 3.0:1 on BOTH #FFFFFF and #161B24 without a plate:
#   - Stem  (#4B6EE0 -> #4162CE): vs #FFF 4.56 / 5.44  |  vs #161B24 3.79 / 3.18
#   - Shell (#229CD6 -> #197FBA): vs #FFF 3.09 / 4.39  |  vs #161B24 5.59 / 3.93
$Palette = @{
    Name  = 'Indigo Cobalt & Arctic Cerulean (B1)'
    stem  = @{
        TopHex   = '#4B6EE0'
        BotHex   = '#4162CE'
        TopColor = [System.Drawing.Color]::FromArgb(255, 0x4B, 0x6E, 0xE0)
        BotColor = [System.Drawing.Color]::FromArgb(255, 0x41, 0x62, 0xCE)
    }
    shell = @{
        TopHex   = '#229CD6'
        BotHex   = '#197FBA'
        TopColor = [System.Drawing.Color]::FromArgb(255, 0x22, 0x9C, 0xD6)
        BotColor = [System.Drawing.Color]::FromArgb(255, 0x19, 0x7F, 0xBA)
    }
}

# Android Adaptive Icon (108dp canvas, 72dp visible viewport, 66dp safe circle)
# Solid deep midnight obsidian-slate (#121824) aligns with Driftless's dark-first
# Prism UI, lifts cleanly off OLED black wallpapers, and yields 3.27..5.75:1 contrast
# across both cobalt stem and arctic cerulean shell.
$AndroidBgHex   = '#FF121824'
$ColorAndroidBg = [System.Drawing.Color]::FromArgb(255, 0x12, 0x18, 0x24)
# Mark width = 774 * 0.050 = 38.70dp, height = 828 * 0.050 = 41.40dp,
# max circumdiameter = 56.67dp (comfortably inside the 66dp safe circle).
$AdaptiveScale  = 0.050

function Ensure-Directory([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
        New-Item -Path $Path -ItemType Directory -Force | Out-Null
    }
}

function Write-Utf8NoBom([string]$Path, [string]$Content) {
    Ensure-Directory (Split-Path -Parent $Path)
    $normalized = ($Content -replace "`r`n", "`n").TrimEnd("`n") + "`n"
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $normalized, $utf8NoBom)
}

function New-SquirclePath([float]$x, [float]$y, [float]$size, [float]$cpRatio = 0.9451754) {
    $half = $size / 2.0
    $cx = $x + $half
    $cy = $y + $half
    $x1 = $x + $size
    $y1 = $y + $size
    $cp = $half * $cpRatio

    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $path.AddBezier($cx, $y, $cx + $cp, $y, $x1, $cy - $cp, $x1, $cy)
    $path.AddBezier($x1, $cy, $x1, $cy + $cp, $cx + $cp, $y1, $cx, $y1)
    $path.AddBezier($cx, $y1, $cx - $cp, $y1, $x, $cy + $cp, $x, $cy)
    $path.AddBezier($x, $cy, $x, $cy - $cp, $cx - $cp, $y, $cx, $y)
    $path.CloseFigure()
    return $path
}

function New-ScaledPolygonPath(
    [object[]]$MasterPoints,
    [float]$centerX,
    [float]$centerY,
    [float]$scale
) {
    $pts = New-Object 'System.Drawing.PointF[]' $MasterPoints.Count
    $half = $MasterSize / 2.0
    for ($i = 0; $i -lt $MasterPoints.Count; $i++) {
        $px = [float]($centerX + ($MasterPoints[$i][0] - $half) * $scale)
        $py = [float]($centerY + ($MasterPoints[$i][1] - $half) * $scale)
        $pts[$i] = New-Object System.Drawing.PointF($px, $py)
    }
    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $path.AddPolygon($pts)
    return $path
}

function New-PartGradientBrush([string]$part, [float]$centerX, [float]$topY, [float]$bottomY) {
    $pal = $Palette[$part]
    # 1px bleed + TileFlipXY prevents GDI+ linear gradient boundary wrap artifacts
    $gradBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
        (New-Object System.Drawing.PointF($centerX, [float]($topY - 1.0))),
        (New-Object System.Drawing.PointF($centerX, [float]($bottomY + 1.0))),
        $pal.TopColor,
        $pal.BotColor
    )
    $gradBrush.WrapMode = [System.Drawing.Drawing2D.WrapMode]::TileFlipXY
    return $gradBrush
}

function Get-PartGradientColorAt([string]$part, [double]$t) {
    $clamped = [Math]::Max(0.0, [Math]::Min(1.0, $t))
    $pal = $Palette[$part]
    $c0 = $pal.TopColor
    $c1 = $pal.BotColor
    $r = [int][Math]::Round($c0.R + ($c1.R - $c0.R) * $clamped)
    $g = [int][Math]::Round($c0.G + ($c1.G - $c0.G) * $clamped)
    $b = [int][Math]::Round($c0.B + ($c1.B - $c0.B) * $clamped)
    return [System.Drawing.Color]::FromArgb(255, $r, $g, $b)
}

function Draw-MonogramMark(
    [System.Drawing.Graphics]$g,
    [float]$centerX,
    [float]$centerY,
    [float]$scale,
    [System.Drawing.Brush]$brush
) {
    $stemPath  = New-ScaledPolygonPath $StemPoints  $centerX $centerY $scale
    $shellPath = New-ScaledPolygonPath $ShellPoints $centerX $centerY $scale
    try {
        $g.FillPath($brush, $stemPath)
        $g.FillPath($brush, $shellPath)
    } finally {
        $stemPath.Dispose()
        $shellPath.Dispose()
    }
}

function Draw-BrandMonogramMark(
    [System.Drawing.Graphics]$g,
    [float]$centerX,
    [float]$centerY,
    [float]$scale
) {
    $half = $MasterSize / 2.0
    $topY = [float]($centerY + ($MarkTopY - $half) * $scale)
    $botY = [float]($centerY + ($MarkBotY - $half) * $scale)

    $stemX  = [float]($centerX + ($StemCenterX  - $half) * $scale)
    $shellX = [float]($centerX + ($ShellCenterX - $half) * $scale)

    $stemBrush  = New-PartGradientBrush 'stem'  $stemX  $topY $botY
    $shellBrush = New-PartGradientBrush 'shell' $shellX $topY $botY
    $stemPath   = New-ScaledPolygonPath $StemPoints  $centerX $centerY $scale
    $shellPath  = New-ScaledPolygonPath $ShellPoints $centerX $centerY $scale
    try {
        $g.FillPath($stemBrush, $stemPath)
        $g.FillPath($shellBrush, $shellPath)
    } finally {
        $stemPath.Dispose()
        $shellPath.Dispose()
        $stemBrush.Dispose()
        $shellBrush.Dispose()
    }
}

function Render-PixelHinted16Logo() {
    # Hand-aligned 16x16 Faceted Monogram D (strict uniform 2px walls, exact 90/45 symmetry):
    #   Stem : cols 2..3, rows 2..13
    #   Gap  : col 4 (crisp 1px transparent separation)
    #   Shell: cols 5..13, rows 2..13 (2px horizontal/vertical/45-deg bevel walls)
    $out = New-Object System.Drawing.Bitmap(16, 16, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($out)
    $g.Clear([System.Drawing.Color]::Transparent)
    $g.Dispose()

    # Left vertical stem (cols 2..3, rows 2..13)
    for ($y = 2; $y -le 13; $y++) {
        $t = ($y - 2) / 11.0
        $c = Get-PartGradientColorAt 'stem' $t
        $out.SetPixel(2, $y, $c)
        $out.SetPixel(3, $y, $c)
    }

    # Right 45-deg chamfered shell (rows 2..13)
    $shellRows = @(
        @( 2,  5, 5),
        @( 3,  5, 6),
        @( 4, 10, 2),
        @( 5, 11, 2),
        @( 6, 12, 2),
        @( 7, 12, 2),
        @( 8, 12, 2),
        @( 9, 12, 2),
        @(10, 11, 2),
        @(11, 10, 2),
        @(12,  5, 6),
        @(13,  5, 5)
    )
    foreach ($row in $shellRows) {
        $y = $row[0]
        $x0 = $row[1]
        $w  = $row[2]
        $t = ($y - 2) / 11.0
        $c = Get-PartGradientColorAt 'shell' $t
        for ($dx = 0; $dx -lt $w; $dx++) {
            $out.SetPixel(($x0 + $dx), $y, $c)
        }
    }

    return $out
}

function Render-LogoBitmap([int]$size) {
    if ($size -eq 16) {
        return Render-PixelHinted16Logo
    }

    # 4x supersampling (minimum 512px, exact 1024px at master size) for crisp anti-aliasing
    $ss = if ($size -ge 1024) { $size } else { [Math]::Max(512, $size * 4) }
    $hi = New-Object System.Drawing.Bitmap($ss, $ss, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($hi)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
    $g.Clear([System.Drawing.Color]::Transparent)

    $k = $ss / $MasterSize
    Draw-BrandMonogramMark $g ([float]($ss / 2.0)) ([float]($ss / 2.0)) ([float]$k)
    $g.Dispose()

    if ($ss -eq $size) {
        return $hi
    }

    $out = New-Object System.Drawing.Bitmap($size, $size, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g2 = [System.Drawing.Graphics]::FromImage($out)
    $g2.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g2.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g2.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g2.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
    $g2.DrawImage($hi, 0, 0, $size, $size)
    $g2.Dispose()
    $hi.Dispose()
    return $out
}

function Render-AdaptivePreviewBitmap([int]$size, [string]$maskKind, [bool]$themedMono = $false) {
    # Simulates Android Adaptive Icon: 108dp canvas cropped to central 72dp circle or squircle
    $ss = [Math]::Max(512, $size * 4)
    $hi = New-Object System.Drawing.Bitmap($ss, $ss, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($hi)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
    $g.Clear([System.Drawing.Color]::Transparent)

    $maskPath = New-Object System.Drawing.Drawing2D.GraphicsPath
    if ($maskKind -eq 'circle') {
        $maskPath.AddEllipse(0.0, 0.0, [float]$ss, [float]$ss)
    } else {
        $maskPath.Dispose()
        $maskPath = New-SquirclePath 0.0 0.0 ([float]$ss) 0.9451754
    }

    $state = $g.Save()
    $g.SetClip($maskPath)
    if ($themedMono) {
        $monoBg = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 0x16, 0x24, 0x38))
        $g.FillRectangle($monoBg, 0, 0, $ss, $ss)
        $monoBg.Dispose()
    } else {
        $bgBrush = New-Object System.Drawing.SolidBrush($ColorAndroidBg)
        $g.FillRectangle($bgBrush, 0, 0, $ss, $ss)
        $bgBrush.Dispose()
    }
    $g.Restore($state)

    # Mark scale inside 72dp visible viewport: AdaptiveScale * (ss / 72)
    $markScale = $AdaptiveScale * ($ss / 72.0)
    if ($themedMono) {
        $tintBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 0xA8, 0xD2, 0xFF))
        Draw-MonogramMark $g ([float]($ss / 2.0)) ([float]($ss / 2.0)) ([float]$markScale) $tintBrush
        $tintBrush.Dispose()
    } else {
        Draw-BrandMonogramMark $g ([float]($ss / 2.0)) ([float]($ss / 2.0)) ([float]$markScale)
    }

    $maskPath.Dispose()
    $g.Dispose()

    $out = New-Object System.Drawing.Bitmap($size, $size, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g2 = [System.Drawing.Graphics]::FromImage($out)
    $g2.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g2.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g2.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g2.DrawImage($hi, 0, 0, $size, $size)
    $g2.Dispose()
    $hi.Dispose()
    return $out
}

function Convert-BitmapToPngBytes([System.Drawing.Bitmap]$bmp) {
    $ms = New-Object System.IO.MemoryStream
    $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
    $bytes = $ms.ToArray()
    $ms.Dispose()
    return ,$bytes
}

function Format-SvgPoints([object[]]$MasterPoints) {
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $fmt = { param([double]$v) $v.ToString('0.###', $inv) }
    return (($MasterPoints | ForEach-Object { "$(& $fmt $_[0]),$(& $fmt $_[1])" }) -join ' ')
}

function Write-BrandLogoSvg([string]$Path) {
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $fmt = { param([double]$v) $v.ToString('0.###', $inv) }

    $stemPtsStr  = Format-SvgPoints $StemPoints
    $shellPtsStr = Format-SvgPoints $ShellPoints
    $stemPal     = $Palette['stem']
    $shellPal    = $Palette['shell']

    $svg = @"
<?xml version="1.0" encoding="UTF-8"?>
<!--
  Driftless Product Logo — Transparent Master Artwork (1024x1024)
  Concept S: Faceted Monogram D (90-deg straight stem + 45-deg double-chamfered zero-radius shell)
  Palette: $($Palette.Name) — Single Dual-Surface Palette (WCAG >= 3:1 on #FFFFFF and #161B24)
    - Stem:  $($stemPal.TopHex) -> $($stemPal.BotHex)
    - Shell: $($shellPal.TopHex) -> $($shellPal.BotHex)
  Generated by scripts/generate-icons.ps1; geometry & stops mirrored 1:1 in app/lib/src/ui/driftless_logo.dart.
-->
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">
  <defs>
    <linearGradient id="driftless-stem" x1="$(& $fmt $StemCenterX)" y1="$(& $fmt $MarkTopY)" x2="$(& $fmt $StemCenterX)" y2="$(& $fmt $MarkBotY)" gradientUnits="userSpaceOnUse">
      <stop offset="0%" stop-color="$($stemPal.TopHex)" />
      <stop offset="100%" stop-color="$($stemPal.BotHex)" />
    </linearGradient>
    <linearGradient id="driftless-shell" x1="$(& $fmt $ShellCenterX)" y1="$(& $fmt $MarkTopY)" x2="$(& $fmt $ShellCenterX)" y2="$(& $fmt $MarkBotY)" gradientUnits="userSpaceOnUse">
      <stop offset="0%" stop-color="$($shellPal.TopHex)" />
      <stop offset="100%" stop-color="$($shellPal.BotHex)" />
    </linearGradient>
  </defs>

  <polygon points="$stemPtsStr" fill="url(#driftless-stem)" />
  <polygon points="$shellPtsStr" fill="url(#driftless-shell)" />
</svg>
"@
    Write-Utf8NoBom $Path $svg
}

function Write-MultiSizeIco([string]$Path, [int[]]$Sizes) {
    Ensure-Directory (Split-Path -Parent $Path)
    $entries = @()
    foreach ($sz in $Sizes) {
        $bmp = Render-LogoBitmap -size $sz
        $png = Convert-BitmapToPngBytes $bmp
        $bmp.Dispose()
        $entries += [PSCustomObject]@{ Size = $sz; Bytes = $png }
    }

    $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write)
    $bw = New-Object System.IO.BinaryWriter($fs)
    try {
        # ICONDIR header (6 bytes)
        $bw.Write([UInt16]0)                  # Reserved
        $bw.Write([UInt16]1)                  # Type = 1 (ICO)
        $bw.Write([UInt16]$entries.Count)     # Image count

        $offset = 6 + 16 * $entries.Count
        foreach ($entry in $entries) {
            $dimByte = if ($entry.Size -ge 256) { [byte]0 } else { [byte]$entry.Size }
            $bw.Write($dimByte)                       # Width (0 = 256)
            $bw.Write($dimByte)                       # Height (0 = 256)
            $bw.Write([byte]0)                        # Color palette count
            $bw.Write([byte]0)                        # Reserved
            $bw.Write([UInt16]1)                      # Color planes
            $bw.Write([UInt16]32)                     # Bits per pixel
            $bw.Write([UInt32]$entry.Bytes.Length)    # PNG payload size
            $bw.Write([UInt32]$offset)                # Payload offset
            $offset += $entry.Bytes.Length
        }

        foreach ($entry in $entries) {
            $bw.Write($entry.Bytes)
        }
    } finally {
        $bw.Dispose()
        $fs.Dispose()
    }
}

function Format-AndroidPolygonPath([object[]]$MasterPoints, [double]$scale) {
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $fmt = { param([double]$v) $v.ToString('0.###', $inv) }
    $half = $MasterSize / 2.0
    $cmds = @()
    for ($i = 0; $i -lt $MasterPoints.Count; $i++) {
        $x = 54.0 + ($MasterPoints[$i][0] - $half) * $scale
        $y = 54.0 + ($MasterPoints[$i][1] - $half) * $scale
        $prefix = if ($i -eq 0) { 'M' } else { 'L' }
        $cmds += "$prefix$(& $fmt $x),$(& $fmt $y)"
    }
    return ($cmds -join ' ') + ' Z'
}

function Write-AndroidVectorDrawables([string]$ResDir) {
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $fmt = { param([double]$v) $v.ToString('0.###', $inv) }
    $half = $MasterSize / 2.0

    $stemPathData  = Format-AndroidPolygonPath $StemPoints  $AdaptiveScale
    $shellPathData = Format-AndroidPolygonPath $ShellPoints $AdaptiveScale

    $startY = 54.0 + ($MarkTopY - $half) * $AdaptiveScale
    $endY   = 54.0 + ($MarkBotY - $half) * $AdaptiveScale
    $stemX  = 54.0 + ($StemCenterX  - $half) * $AdaptiveScale
    $shellX = 54.0 + ($ShellCenterX - $half) * $AdaptiveScale

    $stemTopArgb  = '#FF' + $Palette['stem'].TopHex.TrimStart('#')
    $stemBotArgb  = '#FF' + $Palette['stem'].BotHex.TrimStart('#')
    $shellTopArgb = '#FF' + $Palette['shell'].TopHex.TrimStart('#')
    $shellBotArgb = '#FF' + $Palette['shell'].BotHex.TrimStart('#')

    $adaptiveXml = @"
<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@drawable/ic_launcher_background" />
    <foreground android:drawable="@drawable/ic_launcher_foreground" />
    <monochrome android:drawable="@drawable/ic_launcher_monochrome" />
</adaptive-icon>
"@

    $bgXml = @"
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp"
    android:height="108dp"
    android:viewportWidth="108"
    android:viewportHeight="108">
    <path
        android:pathData="M0,0h108v108h-108z"
        android:fillColor="$AndroidBgHex" />
</vector>
"@

    $fgXml = @"
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    xmlns:aapt="http://schemas.android.com/aapt"
    android:width="108dp"
    android:height="108dp"
    android:viewportWidth="108"
    android:viewportHeight="108">
    <path android:pathData="$stemPathData">
        <aapt:attr name="android:fillColor">
            <gradient
                android:type="linear"
                android:startX="$(& $fmt $stemX)"
                android:startY="$(& $fmt $startY)"
                android:endX="$(& $fmt $stemX)"
                android:endY="$(& $fmt $endY)">
                <item android:offset="0.0" android:color="$stemTopArgb" />
                <item android:offset="1.0" android:color="$stemBotArgb" />
            </gradient>
        </aapt:attr>
    </path>
    <path android:pathData="$shellPathData">
        <aapt:attr name="android:fillColor">
            <gradient
                android:type="linear"
                android:startX="$(& $fmt $shellX)"
                android:startY="$(& $fmt $startY)"
                android:endX="$(& $fmt $shellX)"
                android:endY="$(& $fmt $endY)">
                <item android:offset="0.0" android:color="$shellTopArgb" />
                <item android:offset="1.0" android:color="$shellBotArgb" />
            </gradient>
        </aapt:attr>
    </path>
</vector>
"@

    $monoXml = @"
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp"
    android:height="108dp"
    android:viewportWidth="108"
    android:viewportHeight="108">
    <path
        android:pathData="$stemPathData"
        android:fillColor="#FFFFFFFF" />
    <path
        android:pathData="$shellPathData"
        android:fillColor="#FFFFFFFF" />
</vector>
"@

    Write-Utf8NoBom (Join-Path $ResDir 'mipmap-anydpi-v26\ic_launcher.xml') $adaptiveXml
    Write-Utf8NoBom (Join-Path $ResDir 'drawable\ic_launcher_background.xml') $bgXml
    Write-Utf8NoBom (Join-Path $ResDir 'drawable\ic_launcher_foreground.xml') $fgXml
    Write-Utf8NoBom (Join-Path $ResDir 'drawable\ic_launcher_monochrome.xml') $monoXml
}

function New-RoundedRectPath([float]$x, [float]$y, [float]$w, [float]$h, [float]$r) {
    $d = $r * 2.0
    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $path.AddArc($x, $y, $d, $d, 180, 90)
    $path.AddArc(($x + $w - $d), $y, $d, $d, 270, 90)
    $path.AddArc(($x + $w - $d), ($y + $h - $d), $d, $d, 0, 90)
    $path.AddArc($x, ($y + $h - $d), $d, $d, 90, 90)
    $path.CloseFigure()
    return $path
}

function Draw-NearestZoom([System.Drawing.Graphics]$g, [System.Drawing.Bitmap]$src, [int]$x, [int]$y, [int]$zoom) {
    $state = $g.Save()
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::NearestNeighbor
    $g.PixelOffsetMode   = [System.Drawing.Drawing2D.PixelOffsetMode]::Half
    $g.DrawImage($src, $x, $y, ($src.Width * $zoom), ($src.Height * $zoom))
    $g.Restore($state)
}

function Write-PreviewSheet([string]$OutPath) {
    Ensure-Directory (Split-Path -Parent $OutPath)
    $w = 1320
    $h = 1260
    $sheet = New-Object System.Drawing.Bitmap($w, $h, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($sheet)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::ClearTypeGridFit
    $g.Clear([System.Drawing.Color]::FromArgb(255, 0x0E, 0x11, 0x17))

    $titleFont   = New-Object System.Drawing.Font('Segoe UI', 19, [System.Drawing.FontStyle]::Bold)
    $sectionFont = New-Object System.Drawing.Font('Segoe UI', 10.5, [System.Drawing.FontStyle]::Bold)
    $labelFont   = New-Object System.Drawing.Font('Segoe UI', 9.5, [System.Drawing.FontStyle]::Regular)
    $monoFont    = New-Object System.Drawing.Font('Consolas', 9.0, [System.Drawing.FontStyle]::Regular)

    $whiteBrush  = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 0xF0, 0xF4, 0xFA))
    $darkText    = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 0x18, 0x22, 0x30))
    $mutedDark   = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 0x94, 0xA3, 0xB8))
    $mutedLight  = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 0x52, 0x62, 0x7A))

    $st = $Palette['stem']
    $sh = $Palette['shell']

    $g.DrawString('Driftless Brand Logo — Concept S (Faceted Monogram D · Blue B1)', $titleFont, $whiteBrush, 40, 22)
    $subtitle = "Single Dual-Surface Palette: Stem $($st.TopHex)->$($st.BotHex) · Shell $($sh.TopHex)->$($sh.BotHex)  |  WCAG >= 3:1 on #FFFFFF & #161B24 · Zero Outline"
    $g.DrawString($subtitle, $labelFont, $mutedDark, 42, 56)

    # -----------------------------------------------------------------------
    # Row 1: Hero Master on Light (#FFFFFF) & Dark (#161B24)
    #        plus 52px About-size & 40px Light/Dark In-App Title Bar mocks
    # -----------------------------------------------------------------------
    $lightHero = New-RoundedRectPath 40 92 608 386 20
    $lightHeroBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 0xFF, 0xFF, 0xFF))
    $g.FillPath($lightHeroBrush, $lightHero)
    $lightHeroBrush.Dispose(); $lightHero.Dispose()

    $darkHero = New-RoundedRectPath 672 92 608 386 20
    $darkHeroBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 0x16, 0x1B, 0x24))
    $g.FillPath($darkHeroBrush, $darkHero)
    $darkHeroBrush.Dispose(); $darkHero.Dispose()

    $g.DrawString('LIGHT SURFACE  (#FFFFFF) · Single Palette (No Plate)', $sectionFont, $mutedLight, 66, 110)
    $g.DrawString('DARK SURFACE  (#161B24) · Single Palette (No Plate)', $sectionFont, $mutedDark, 698, 110)

    $logo220 = Render-LogoBitmap 220
    $logo64  = Render-LogoBitmap 64
    $logo52  = Render-LogoBitmap 52
    $logo48  = Render-LogoBitmap 48
    $logo32  = Render-LogoBitmap 32
    $logo24  = Render-LogoBitmap 24
    $logo18  = Render-LogoBitmap 18
    $logo16  = Render-LogoBitmap 16

    # Light Hero
    $g.DrawImage($logo220, 80, 144)
    $g.DrawString('220px master', $labelFont, $mutedLight, 148, 370)
    $g.DrawImage($logo64, 356, 186)
    $g.DrawString('64px', $labelFont, $mutedLight, 372, 260)
    $g.DrawImage($logo52, 460, 198)
    $g.DrawString('52px (About)', $labelFont, $mutedLight, 446, 260)
    $g.DrawImage($logo32, 372, 304)
    $g.DrawString('32px', $labelFont, $mutedLight, 374, 344)
    $g.DrawImage($logo16, 478, 312)
    $g.DrawString('16px (hinted)', $labelFont, $mutedLight, 450, 344)

    # Light In-App Title Bar mock (#F5F7FA)
    $ltTb = New-RoundedRectPath 66 416 556 40 10
    $ltTbBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 0xF5, 0xF7, 0xFA))
    $ltTbPen   = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(255, 0xDF, 0xE5, 0xEE), 1.0)
    $g.FillPath($ltTbBrush, $ltTb)
    $g.DrawPath($ltTbPen, $ltTb)
    $ltTbBrush.Dispose(); $ltTbPen.Dispose(); $ltTb.Dispose()
    $g.DrawImage($logo18, 80, 427)
    $g.DrawString('Driftless', $sectionFont, $darkText, 106, 426)
    $g.DrawString('In-App Light Title Bar (#F5F7FA · 18px)', $labelFont, $mutedLight, 362, 427)

    # Dark Hero
    $g.DrawImage($logo220, 712, 144)
    $g.DrawString('220px master', $labelFont, $mutedDark, 780, 370)
    $g.DrawImage($logo64, 988, 186)
    $g.DrawString('64px', $labelFont, $mutedDark, 1004, 260)
    $g.DrawImage($logo52, 1092, 198)
    $g.DrawString('52px (About)', $labelFont, $mutedDark, 1078, 260)
    $g.DrawImage($logo32, 1004, 304)
    $g.DrawString('32px', $labelFont, $mutedDark, 1006, 344)
    $g.DrawImage($logo16, 1110, 312)
    $g.DrawString('16px (hinted)', $labelFont, $mutedDark, 1082, 344)

    # Dark In-App Title Bar mock (#0F1520)
    $dkTb = New-RoundedRectPath 698 416 556 40 10
    $dkTbBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 0x0F, 0x15, 0x20))
    $dkTbPen   = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(255, 0x24, 0x2E, 0x3F), 1.0)
    $g.FillPath($dkTbBrush, $dkTb)
    $g.DrawPath($dkTbPen, $dkTb)
    $dkTbBrush.Dispose(); $dkTbPen.Dispose(); $dkTb.Dispose()
    $g.DrawImage($logo18, 712, 427)
    $g.DrawString('Driftless', $sectionFont, $whiteBrush, 738, 426)
    $g.DrawString('In-App Dark Title Bar (#0F1520 · 18px)', $labelFont, $mutedDark, 994, 427)

    # -----------------------------------------------------------------------
    # Row 2: Windows ICO — Light Taskbar (#ECEFF4)
    # -----------------------------------------------------------------------
    $ltBar = New-RoundedRectPath 40 498 1240 194 20
    $ltBarBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 0xEC, 0xEF, 0xF4))
    $g.FillPath($ltBarBrush, $ltBar)
    $ltBarBrush.Dispose(); $ltBar.Dispose()

    $g.DrawString('WINDOWS ICO — LIGHT TASKBAR  (#ECEFF4) · 7 sizes (16..256px) · Crisp Cobalt & Cerulean (No Outline Needed)', $sectionFont, $mutedLight, 66, 516)
    $g.DrawImage($logo48, 86, 572)
    $g.DrawString('48px', $labelFont, $mutedLight, 94, 654)
    $g.DrawImage($logo32, 206, 580)
    $g.DrawString('32px', $labelFont, $mutedLight, 206, 654)
    $g.DrawImage($logo16, 316, 588)
    $g.DrawString('16px', $labelFont, $mutedLight, 310, 654)

    # Simulated Windows 11 Light Taskbar Pill
    $pillL = New-RoundedRectPath 404 566 244 56 12
    $pillLBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 0xF7, 0xF9, 0xFC))
    $pillLPen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(255, 0xD8, 0xE0, 0xEB), 1.0)
    $g.FillPath($pillLBrush, $pillL)
    $g.DrawPath($pillLPen, $pillL)
    $pillLBrush.Dispose(); $pillLPen.Dispose(); $pillL.Dispose()
    $g.DrawImage($logo32, 428, 578)
    $g.DrawImage($logo16, 486, 586)
    $g.DrawString('Driftless', $sectionFont, $darkText, 514, 584)
    $g.DrawString('Win11 Light Pill (#F7F9FC)', $labelFont, $mutedLight, 444, 654)

    Draw-NearestZoom $g $logo32 760 564 2
    $g.DrawString('32px @ 2x', $labelFont, $mutedLight, 762, 654)
    Draw-NearestZoom $g $logo24 914 572 2
    $g.DrawString('24px @ 2x', $labelFont, $mutedLight, 908, 654)
    Draw-NearestZoom $g $logo16 1084 564 4
    $g.DrawString('16px @ 4x (hand-aligned)', $labelFont, $mutedLight, 1046, 654)

    # -----------------------------------------------------------------------
    # Row 3: Windows ICO — Dark Taskbar (#1F1F1F)
    # -----------------------------------------------------------------------
    $dkBar = New-RoundedRectPath 40 712 1240 194 20
    $dkBarBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 0x1F, 0x1F, 0x1F))
    $g.FillPath($dkBarBrush, $dkBar)
    $dkBarBrush.Dispose(); $dkBar.Dispose()

    $g.DrawString('WINDOWS ICO — DARK TASKBAR  (#1F1F1F) · Every Stop >= 3.03:1 on #1F1F1F · Zero Halo', $sectionFont, $mutedDark, 66, 730)
    $g.DrawImage($logo48, 86, 786)
    $g.DrawString('48px', $labelFont, $mutedDark, 94, 868)
    $g.DrawImage($logo32, 206, 794)
    $g.DrawString('32px', $labelFont, $mutedDark, 206, 868)
    $g.DrawImage($logo16, 316, 802)
    $g.DrawString('16px', $labelFont, $mutedDark, 310, 868)

    # Simulated Windows 11 Dark Taskbar Pill
    $pillD = New-RoundedRectPath 404 780 244 56 12
    $pillDBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 0x2B, 0x2B, 0x2B))
    $pillDPen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(255, 0x3C, 0x3C, 0x3C), 1.0)
    $g.FillPath($pillDBrush, $pillD)
    $g.DrawPath($pillDPen, $pillD)
    $pillDBrush.Dispose(); $pillDPen.Dispose(); $pillD.Dispose()
    $g.DrawImage($logo32, 428, 792)
    $g.DrawImage($logo16, 486, 800)
    $g.DrawString('Driftless', $sectionFont, $whiteBrush, 514, 798)
    $g.DrawString('Win11 Dark Pill (#2B2B2B)', $labelFont, $mutedDark, 444, 868)

    Draw-NearestZoom $g $logo32 760 778 2
    $g.DrawString('32px @ 2x', $labelFont, $mutedDark, 762, 868)
    Draw-NearestZoom $g $logo24 914 786 2
    $g.DrawString('24px @ 2x', $labelFont, $mutedDark, 908, 868)
    Draw-NearestZoom $g $logo16 1084 778 4
    $g.DrawString('16px @ 4x (hand-aligned)', $labelFont, $mutedDark, 1046, 868)

    $logo220.Dispose(); $logo64.Dispose(); $logo52.Dispose()
    $logo48.Dispose(); $logo32.Dispose(); $logo24.Dispose(); $logo18.Dispose(); $logo16.Dispose()

    # -----------------------------------------------------------------------
    # Row 4: Android Adaptive Icons (#121824 Deep Midnight Plate) + Legend
    # -----------------------------------------------------------------------
    $adaptCard = New-RoundedRectPath 40 926 1240 296 20
    $adaptBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 0x16, 0x1B, 0x24))
    $g.FillPath($adaptBrush, $adaptCard)
    $adaptBrush.Dispose(); $adaptCard.Dispose()

    $g.DrawString('ANDROID ADAPTIVE ICON  (108dp canvas · 66dp safe zone · Solid #121824 Deep Obsidian-Slate Plate)', $sectionFont, $mutedDark, 66, 946)

    # Light wallpaper pad behind Circle
    $lightWall = New-RoundedRectPath 66 980 184 184 18
    $lightWallBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 0xEA, 0xEF, 0xF5))
    $g.FillPath($lightWallBrush, $lightWall)
    $lightWallBrush.Dispose(); $lightWall.Dispose()

    # Dark OLED wallpaper pad behind Squircle
    $darkWall = New-RoundedRectPath 278 980 184 184 18
    $darkWallBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 0x05, 0x07, 0x0B))
    $g.FillPath($darkWallBrush, $darkWall)
    $darkWallBrush.Dispose(); $darkWall.Dispose()

    # Neutral surface pad behind Android 13 Monochrome
    $monoWall = New-RoundedRectPath 490 980 184 184 18
    $monoWallBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 0x1F, 0x26, 0x33))
    $g.FillPath($monoWallBrush, $monoWall)
    $monoWallBrush.Dispose(); $monoWall.Dispose()

    $adaptiveItems = @(
        @{ Kind = 'circle';   Mono = $false; Label = 'Circle (on light)';     X = 100; Y = 1014; LabelX = 102 },
        @{ Kind = 'squircle'; Mono = $false; Label = 'Squircle (on OLED)';    X = 312; Y = 1014; LabelX = 308 },
        @{ Kind = 'circle';   Mono = $true;  Label = 'Android 13 Monochrome'; X = 524; Y = 1014; LabelX = 508 }
    )
    foreach ($item in $adaptiveItems) {
        $bmp = Render-AdaptivePreviewBitmap 116 $item.Kind $item.Mono
        $g.DrawImage($bmp, $item.X, $item.Y)
        $g.DrawString($item.Label, $labelFont, $mutedDark, $item.LabelX, 1176)
        $bmp.Dispose()
    }

    # Palette & Contrast Swatches
    $g.DrawString('PICKED PALETTE — B1 (INDIGO COBALT & ARCTIC CERULEAN)', $sectionFont, $mutedDark, 720, 982)
    $swatches = @(
        @{ Label = "Stem   $($st.TopHex) -> $($st.BotHex)  (W: 4.56-5.44  D: 3.79-3.18)"; Top = $st.TopColor; Bot = $st.BotColor; Y = 1014 },
        @{ Label = "Shell  $($sh.TopHex) -> $($sh.BotHex)  (W: 3.09-4.39  D: 5.59-3.93)"; Top = $sh.TopColor; Bot = $sh.BotColor; Y = 1048 },
        @{ Label = "Plate  #121824 (Android Adaptive BG · 3.27-5.75:1)";                    Top = $ColorAndroidBg; Bot = $ColorAndroidBg; Y = 1082 }
    )
    $plateOutline = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(255, 0x3A, 0x46, 0x5C), 1.0)
    foreach ($sw in $swatches) {
        $swBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
            (New-Object System.Drawing.PointF(730.0, [float]($sw.Y - 1.0))),
            (New-Object System.Drawing.PointF(730.0, [float]($sw.Y + 21.0))),
            $sw.Top,
            $sw.Bot
        )
        $g.FillRectangle($swBrush, 720, $sw.Y, 20, 20)
        $g.DrawRectangle($plateOutline, 720, $sw.Y, 20, 20)
        $swBrush.Dispose()
        $g.DrawString($sw.Label, $monoFont, $whiteBrush, 750, ($sw.Y + 2))
    }
    $plateOutline.Dispose()

    $g.DrawString('GEOMETRY SPEC (1024x1024 MASTER · 9/8 TIGHT CROP)', $sectionFont, $mutedDark, 720, 1124)
    $g.DrawString('Stem  : 125..314 x 98..926 (189x828) · Gap: 81u (314..395)', $monoFont, $mutedDark, 720, 1150)
    $g.DrawString('Shell : 395..899 x 98..926 · 45-deg bevels · zero rounding', $monoFont, $mutedDark, 720, 1170)

    $titleFont.Dispose(); $sectionFont.Dispose(); $labelFont.Dispose(); $monoFont.Dispose()
    $whiteBrush.Dispose(); $darkText.Dispose(); $mutedDark.Dispose(); $mutedLight.Dispose()
    $g.Dispose()
    $sheet.Save($OutPath, [System.Drawing.Imaging.ImageFormat]::Png)
    $sheet.Dispose()
}

# ---------------------------------------------------------------------------
# Execute Generation
# ---------------------------------------------------------------------------
Write-Host "Generating Brand Logo SVG (Concept S · B1) -> $brandSvgPath"
Write-BrandLogoSvg -Path $brandSvgPath

Write-Host "Generating Brand Logo PNG (1024x1024) -> $brandPngPath"
Ensure-Directory (Split-Path -Parent $brandPngPath)
$masterPng = Render-LogoBitmap -size 1024
$masterPng.Save($brandPngPath, [System.Drawing.Imaging.ImageFormat]::Png)
$masterPng.Dispose()

Write-Host "Generating Windows ICO (16..256px) -> $winIcoPath"
Write-MultiSizeIco -Path $winIcoPath -Sizes @(16, 24, 32, 48, 64, 128, 256)

Write-Host "Generating Android Adaptive Icon XMLs -> $androidResDir"
Write-AndroidVectorDrawables -ResDir $androidResDir

$androidMipmaps = [ordered]@{
    'mipmap-mdpi'    = 48
    'mipmap-hdpi'    = 72
    'mipmap-xhdpi'   = 96
    'mipmap-xxhdpi'  = 144
    'mipmap-xxxhdpi' = 192
}
foreach ($kv in $androidMipmaps.GetEnumerator()) {
    $outPng = Join-Path $androidResDir "$($kv.Key)\ic_launcher.png"
    Ensure-Directory (Split-Path -Parent $outPng)
    $bmp = Render-AdaptivePreviewBitmap $kv.Value 'squircle' $false
    $bmp.Save($outPng, [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
    Write-Host "Generated $($kv.Key)\ic_launcher.png ($($kv.Value)x$($kv.Value) squircle dark-plate)"
}

if (-not [string]::IsNullOrWhiteSpace($PreviewPath)) {
    Write-Host "Generating preview sheet -> $PreviewPath"
    Write-PreviewSheet -OutPath $PreviewPath
}

Write-Host "Logo & icon generation complete."
