# 方案 A（开放无框 · 时间轴双色线条图标）多尺寸 PNG 光栅化脚本
# 几何基准与 icon_line_timeline_v2a.svg 及 ic_launcher_foreground.xml 保持一致。

param(
    [string]$ProjectRoot = (Split-Path -Parent $PSScriptRoot),
    [string]$WorkspaceRoot = (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)),
    [string]$PreviewOutPath = "C:\Users\123\.gemini\antigravity\brain\2c394321-61df-4373-99f1-5ab0c8054813\icon_v2a_applied_preview.png"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

Add-Type -AssemblyName System.Drawing

function New-SquirclePath {
    param([float]$X, [float]$Y, [float]$Size, [float]$Radius)
    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $d = $Radius * 2.0
    $path.AddArc($X, $Y, $d, $d, 180, 90)
    $path.AddArc($X + $Size - $d, $Y, $d, $d, 270, 90)
    $path.AddArc($X + $Size - $d, $Y + $Size - $d, $d, $d, 0, 90)
    $path.AddArc($X, $Y + $Size - $d, $d, $d, 90, 90)
    $path.CloseFigure()
    return $path
}

function Draw-TimelineIconForeground {
    param(
        [System.Drawing.Graphics]$Graphics,
        [float]$OriginX,
        [float]$OriginY,
        [float]$CanvasSize,
        [float]$Scale = 1.0
    )

    $u = ($CanvasSize * $Scale) / 100.0
    $ox = $OriginX + ($CanvasSize * (1.0 - $Scale) / 2.0)
    $oy = $OriginY + ($CanvasSize * (1.0 - $Scale) / 2.0)

    $charcoal = [System.Drawing.Color]::FromArgb(255, 0x2C, 0x35, 0x45)
    $blue = [System.Drawing.Color]::FromArgb(255, 0x1A, 0x73, 0xE8)
    $strokeWidth = [float](3.8 * $u)

    $penCharcoal = New-Object System.Drawing.Pen($charcoal, $strokeWidth)
    $penCharcoal.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
    $penCharcoal.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
    $penCharcoal.LineJoin = [System.Drawing.Drawing2D.LineJoin]::Round

    $penBlue = New-Object System.Drawing.Pen($blue, $strokeWidth)
    $penBlue.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
    $penBlue.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
    $penBlue.LineJoin = [System.Drawing.Drawing2D.LineJoin]::Round

    $brushBlue = New-Object System.Drawing.SolidBrush($blue)

    try {
        # 1. 左侧时间轴竖线 (27, 31.2) -> (27, 68.8)
        $Graphics.DrawLine(
            $penCharcoal,
            [float]($ox + 27.0 * $u), [float]($oy + 31.2 * $u),
            [float]($ox + 27.0 * $u), [float]($oy + 68.8 * $u)
        )

        # 2. 顶部与底部空心圆节点 r = 6.2
        $rNode = 6.2
        $Graphics.DrawEllipse(
            $penCharcoal,
            [float]($ox + (27.0 - $rNode) * $u),
            [float]($oy + (25.0 - $rNode) * $u),
            [float](2.0 * $rNode * $u),
            [float](2.0 * $rNode * $u)
        )
        $Graphics.DrawEllipse(
            $penCharcoal,
            [float]($ox + (27.0 - $rNode) * $u),
            [float]($oy + (75.0 - $rNode) * $u),
            [float](2.0 * $rNode * $u),
            [float](2.0 * $rNode * $u)
        )

        # 3. 中间实心蓝点 r = 7.5
        $rBlue = 7.5
        $Graphics.FillEllipse(
            $brushBlue,
            [float]($ox + (27.0 - $rBlue) * $u),
            [float]($oy + (50.0 - $rBlue) * $u),
            [float](2.0 * $rBlue * $u),
            [float](2.0 * $rBlue * $u)
        )

        # 4. 右侧顶部炭灰水平线 (44, 25) -> (79, 25)
        $Graphics.DrawLine(
            $penCharcoal,
            [float]($ox + 44.0 * $u), [float]($oy + 25.0 * $u),
            [float]($ox + 79.0 * $u), [float]($oy + 25.0 * $u)
        )

        # 5. 右侧中间空心圆角蓝胶囊 x=44..79, y=43.5..56.5 (h=13.0)
        $capLeft = [float]($ox + 44.0 * $u)
        $capTop = [float]($oy + 43.5 * $u)
        $capRight = [float]($ox + 79.0 * $u)
        $capH = [float](13.0 * $u)

        $capsule = New-Object System.Drawing.Drawing2D.GraphicsPath
        $capsule.AddArc($capLeft, $capTop, $capH, $capH, 90, 180)
        $capsule.AddArc($capRight - $capH, $capTop, $capH, $capH, 270, 180)
        $capsule.CloseFigure()
        try {
            $Graphics.DrawPath($penBlue, $capsule)
        } finally {
            $capsule.Dispose()
        }

        # 6. 右侧底部炭灰水平短线 (44, 75) -> (69, 75)
        $Graphics.DrawLine(
            $penCharcoal,
            [float]($ox + 44.0 * $u), [float]($oy + 75.0 * $u),
            [float]($ox + 69.0 * $u), [float]($oy + 75.0 * $u)
        )
    } finally {
        $penCharcoal.Dispose()
        $penBlue.Dispose()
        $brushBlue.Dispose()
    }
}

function Save-IconPng {
    param(
        [string]$Path,
        [int]$Size,
        [float]$Scale = 1.0
    )

    $dir = Split-Path -Parent $Path
    if (-not (Test-Path $dir)) {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
    }

    $bmp = New-Object System.Drawing.Bitmap($Size, $Size, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    try {
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
        $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $g.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
        $g.Clear([System.Drawing.Color]::White)
        Draw-TimelineIconForeground -Graphics $g -OriginX 0 -OriginY 0 -CanvasSize $Size -Scale $Scale
        $bmp.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png)
    } finally {
        $g.Dispose()
        $bmp.Dispose()
    }
}

function Save-TriplePreview {
    param([string]$OutPath)

    $dir = Split-Path -Parent $OutPath
    if (-not (Test-Path $dir)) {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
    }

    $w = 1200
    $h = 440
    $bmp = New-Object System.Drawing.Bitmap($w, $h, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    try {
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
        $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $g.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
        $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit

        $bgColor = [System.Drawing.Color]::FromArgb(255, 0xF5, 0xF6, 0xF8)
        $g.Clear($bgColor)

        $iconSize = 240.0
        $y = 76.0
        $xs = @(120.0, 480.0, 840.0)
        $labels = @("Squircle (Adaptive)", "Circle (Adaptive)", "Square 192px (Legacy)")

        $whiteBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::White)
        $borderPen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(255, 0xE5, 0xE7, 0xEB), 1.5)
        $textBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 0x6B, 0x72, 0x80))
        $font = New-Object System.Drawing.Font("Segoe UI", 13, [System.Drawing.FontStyle]::Regular)
        $sf = New-Object System.Drawing.StringFormat
        $sf.Alignment = [System.Drawing.StringAlignment]::Center

        try {
            for ($i = 0; $i -lt 3; $i++) {
                $x = $xs[$i]
                $clipPath = New-Object System.Drawing.Drawing2D.GraphicsPath
                if ($i -eq 0) {
                    $clipPath = New-SquirclePath -X $x -Y $y -Size $iconSize -Radius 56.0
                } elseif ($i -eq 1) {
                    $clipPath.AddEllipse([float]$x, [float]$y, [float]$iconSize, [float]$iconSize)
                } else {
                    $clipPath = New-SquirclePath -X $x -Y $y -Size $iconSize -Radius 26.0
                }

                # 柔和多层投影
                for ($s = 5; $s -ge 1; $s--) {
                    $alpha = 5 + (6 - $s) * 2
                    $shadowBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb($alpha, 17, 24, 39))
                    $shadowPath = $clipPath.Clone()
                    $m = New-Object System.Drawing.Drawing2D.Matrix
                    $m.Translate(0, [float]($s * 2.2))
                    $shadowPath.Transform($m)
                    $g.FillPath($shadowBrush, $shadowPath)
                    $m.Dispose()
                    $shadowPath.Dispose()
                    $shadowBrush.Dispose()
                }

                $g.FillPath($whiteBrush, $clipPath)
                $state = $g.Save()
                $g.SetClip($clipPath)
                Draw-TimelineIconForeground -Graphics $g -OriginX $x -OriginY $y -CanvasSize $iconSize -Scale 1.0
                $g.Restore($state)
                $g.DrawPath($borderPen, $clipPath)
                $clipPath.Dispose()

                $g.DrawString($labels[$i], $font, $textBrush, [float]($x + $iconSize / 2.0), [float]($y + $iconSize + 30.0), $sf)
            }
        } finally {
            $whiteBrush.Dispose()
            $borderPen.Dispose()
            $textBrush.Dispose()
            $font.Dispose()
            $sf.Dispose()
        }

        $bmp.Save($OutPath, [System.Drawing.Imaging.ImageFormat]::Png)
    } finally {
        $g.Dispose()
        $bmp.Dispose()
    }
}

$targets = @(
    @{ Path = (Join-Path $ProjectRoot "android\app\src\main\res\mipmap-mdpi\ic_launcher.png"); Size = 48; Scale = 1.0 },
    @{ Path = (Join-Path $ProjectRoot "android\app\src\main\res\mipmap-hdpi\ic_launcher.png"); Size = 72; Scale = 1.0 },
    @{ Path = (Join-Path $ProjectRoot "android\app\src\main\res\mipmap-xhdpi\ic_launcher.png"); Size = 96; Scale = 1.0 },
    @{ Path = (Join-Path $ProjectRoot "android\app\src\main\res\mipmap-xxhdpi\ic_launcher.png"); Size = 144; Scale = 1.0 },
    @{ Path = (Join-Path $ProjectRoot "android\app\src\main\res\mipmap-xxxhdpi\ic_launcher.png"); Size = 192; Scale = 1.0 },
    @{ Path = (Join-Path $ProjectRoot "web\favicon.png"); Size = 64; Scale = 1.0 },
    @{ Path = (Join-Path $ProjectRoot "web\icons\Icon-192.png"); Size = 192; Scale = 1.0 },
    @{ Path = (Join-Path $ProjectRoot "web\icons\Icon-512.png"); Size = 512; Scale = 1.0 },
    @{ Path = (Join-Path $ProjectRoot "web\icons\Icon-maskable-192.png"); Size = 192; Scale = 0.80 },
    @{ Path = (Join-Path $ProjectRoot "web\icons\Icon-maskable-512.png"); Size = 512; Scale = 0.80 },
    @{ Path = (Join-Path $WorkspaceRoot "外观稿\图标方案\icon_line_timeline_v2a_vector_1024.png"); Size = 1024; Scale = 1.0 }
)

foreach ($t in $targets) {
    Save-IconPng -Path $t.Path -Size $t.Size -Scale $t.Scale
    Write-Output "Generated: $($t.Path) ($($t.Size)x$($t.Size), scale=$($t.Scale))"
}

Save-TriplePreview -OutPath $PreviewOutPath
Write-Output "Generated preview: $PreviewOutPath"
