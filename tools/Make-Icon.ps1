<#
.SYNOPSIS
    Draws Video Games Shelf's icon: a dark game controller standing on a shelf, on a solid rounded coin-gold tile.

.DESCRIPTION
    Writes assets\Video-Games-Shelf.ico (16, 20, 24, 32, 40, 48, 64 and 256 pixels, each drawn at its own size so
    small ones stay sharp) and assets\Video-Games-Shelf.png (256 pixels, for the README, the About box and the web
    page). The tile fills the whole square, so the taskbar icon is full size and solid. Run it again with -Colour
    when the app's colour changes ($script:AccentColour in src\Video-Games-Shelf.ps1).

.EXAMPLE
    .\tools\Make-Icon.ps1 -Colour '#C99A06'

.NOTES
    Copyright (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
#>

#Requires -Version 5.1
[CmdletBinding()]
param(
    [ValidatePattern('^#[0-9A-Fa-f]{6}$')][string]$Colour = '#C99A06',
    [ValidatePattern('^#[0-9A-Fa-f]{6}$')][string]$Ink = '#221A00',
    [string]$OutDir
)

$ErrorActionPreference = 'Stop'
if (-not $OutDir) { $OutDir = Join-Path (Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)) 'assets' }
Add-Type -AssemblyName System.Drawing

function New-RoundRect([single]$X, [single]$Y, [single]$W, [single]$H, [single]$R) {
    $p = New-Object Drawing.Drawing2D.GraphicsPath
    if ($R -le 0.5) { $p.AddRectangle((New-Object Drawing.RectangleF $X, $Y, $W, $H)); return $p }
    $d = 2 * $R
    $p.AddArc($X, $Y, $d, $d, 180, 90); $p.AddArc($X + $W - $d, $Y, $d, $d, 270, 90)
    $p.AddArc($X + $W - $d, $Y + $H - $d, $d, $d, 0, 90); $p.AddArc($X, $Y + $H - $d, $d, $d, 90, 90); $p.CloseFigure()
    return $p
}

function New-IconImage([int]$Size) {
    $bmp = New-Object Drawing.Bitmap $Size, $Size, ([Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.InterpolationMode = 'HighQualityBicubic'; $g.PixelOffsetMode = 'HighQuality'
    $g.Clear([Drawing.Color]::Transparent)
    $s = [single]$Size
    $base = [Drawing.ColorTranslator]::FromHtml($Colour)
    $top = [Drawing.Color]::FromArgb(255, [Math]::Min(255, $base.R + 34), [Math]::Min(255, $base.G + 30), [Math]::Min(255, $base.B + 20))
    $low = [Drawing.Color]::FromArgb(255, [int]($base.R * 0.86), [int]($base.G * 0.86), [int]($base.B * 0.86))
    $dark = [Drawing.ColorTranslator]::FromHtml($Ink)
    $inkBrush = New-Object Drawing.SolidBrush $dark
    $goldBrush = New-Object Drawing.SolidBrush $top
    $small = $Size -le 24

    # The tile: the whole square, rounded corners (less rounded when tiny, so the corners stay filled), coin-gold gradient.
    $r = if ($small) { $s * 0.16 } else { $s * 0.2 }
    $tile = New-RoundRect 0 0 $s $s $r
    $brush = New-Object Drawing.Drawing2D.LinearGradientBrush (New-Object Drawing.RectangleF 0, 0, $s, $s), $top, $low, 90.0
    $g.FillPath($brush, $tile)
    # A thin lighter rim, like the edge of a coin (big sizes only).
    if ($Size -ge 48) {
        $rim = New-Object Drawing.Pen ([Drawing.Color]::FromArgb(110, 255, 244, 200)), ([single]($s * 0.018))
        $in = $s * 0.03
        $g.DrawPath($rim, (New-RoundRect $in $in ($s - 2 * $in) ($s - 2 * $in) ($r * 0.85)))
    }

    # The controller: a rounded body with two grips, in the dark ink.
    $by = if ($small) { $s * 0.22 } else { $s * 0.25 }
    $bh = if ($small) { $s * 0.34 } else { $s * 0.30 }
    $bx = $s * 0.13; $bw = $s * 0.74
    $body = New-Object Drawing.Drawing2D.GraphicsPath
    $body.FillMode = 'Winding'
    $body.AddPath((New-RoundRect $bx $by $bw $bh ([single]($bh * 0.48))), $false)
    $gr = if ($small) { $s * 0.15 } else { $s * 0.135 }
    $gy = $by + $bh * 0.62
    $body.AddEllipse([single]($bx + $s * 0.02), [single]$gy, [single](2 * $gr), [single](2 * $gr))
    $body.AddEllipse([single]($bx + $bw - $s * 0.02 - 2 * $gr), [single]$gy, [single](2 * $gr), [single](2 * $gr))
    $g.FillPath($inkBrush, $body)

    # Its d-pad and buttons, in gold (left out when too small to see).
    if ($Size -ge 24) {
        $cx = $bx + $bw * 0.26; $cy = $by + $bh * 0.50
        $arm = $s * 0.085; $thick = [Math]::Max(1.6, $s * 0.05)
        $g.FillRectangle($goldBrush, [single]($cx - $arm), [single]($cy - $thick / 2), [single](2 * $arm), [single]$thick)
        $g.FillRectangle($goldBrush, [single]($cx - $thick / 2), [single]($cy - $arm), [single]$thick, [single](2 * $arm))
        $bxc = $bx + $bw * 0.74; $off = $s * 0.062; $br = [Math]::Max(1.3, $s * 0.03)
        $dots = if ($Size -ge 40) { @(@(0, -1), @(1, 0), @(0, 1), @(-1, 0)) } else { @(@(-0.7, 0.2), @(0.7, -0.4)) }
        foreach ($d in $dots) {
            $px = $bxc + $d[0] * $off; $py = $cy + $d[1] * $off
            $g.FillEllipse($goldBrush, [single]($px - $br), [single]($py - $br), [single](2 * $br), [single](2 * $br))
        }
    }

    # The shelf it stands on: a plank with two brackets under it.
    $py = if ($small) { $s * 0.80 } else { $s * 0.76 }
    $ph = if ($small) { [Math]::Max(2, $s * 0.10) } else { $s * 0.07 }
    $g.FillPath($inkBrush, (New-RoundRect ([single]($s * 0.08)) ([single]$py) ([single]($s * 0.84)) ([single]$ph) ([single]([Math]::Min($ph / 2, $s * 0.02)))))
    if (-not $small) {
        foreach ($x in 0.22, 0.78) {
            $tri = New-Object Drawing.Drawing2D.GraphicsPath
            $tri.AddLines([Drawing.PointF[]]@(
                    (New-Object Drawing.PointF ([single]($s * ($x - 0.05))), ([single]($py + $ph))),
                    (New-Object Drawing.PointF ([single]($s * ($x + 0.05))), ([single]($py + $ph))),
                    (New-Object Drawing.PointF ([single]($s * $x)), ([single]($py + $ph + $s * 0.08)))))
            $tri.CloseFigure()
            $g.FillPath($inkBrush, $tri)
        }
    }
    $g.Dispose()
    return $bmp
}

$sizes = 16, 20, 24, 32, 40, 48, 64, 256
$pngs = foreach ($sz in $sizes) {
    $img = New-IconImage $sz
    $ms = New-Object IO.MemoryStream
    $img.Save($ms, [Drawing.Imaging.ImageFormat]::Png)
    if ($sz -eq 256) { $img.Save((Join-Path $OutDir 'Video-Games-Shelf.png'), [Drawing.Imaging.ImageFormat]::Png) }
    $img.Dispose()
    , $ms.ToArray()
}
# An .ico with a PNG for every size (Windows Vista and later read these).
$out = New-Object IO.MemoryStream
$bw = New-Object IO.BinaryWriter $out
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $sz = $sizes[$i]; $len = $pngs[$i].Length
    $bw.Write([byte]($sz % 256)); $bw.Write([byte]($sz % 256)); $bw.Write([byte]0); $bw.Write([byte]0)
    $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$len); $bw.Write([uint32]$offset)
    $offset += $len
}
foreach ($pn in $pngs) { $bw.Write($pn) }
$bw.Flush()
[IO.File]::WriteAllBytes((Join-Path $OutDir 'Video-Games-Shelf.ico'), $out.ToArray())
Write-Output "Video-Games-Shelf.ico ($($sizes -join ', ') px) and Video-Games-Shelf.png in $OutDir, colour $Colour"
