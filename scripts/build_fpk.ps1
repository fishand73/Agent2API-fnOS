<#
.SYNOPSIS
    Generate Agent2API fnOS icons and build/verify the .fpk package on Windows (zero external dependencies).
.EXAMPLE
    powershell -ExecutionPolicy Bypass -File scripts\build_fpk.ps1
#>
[CmdletBinding()]
param(
    [switch]$UseFnpack,
    [switch]$NoSign,
    [string]$OutputPath = ""
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

Add-Type -AssemblyName System.Drawing

$RootDir = Split-Path -Parent $PSScriptRoot
$FpkSrc  = Join-Path $RootDir "fpk"
$DistDir = Join-Path $RootDir "dist"

# ---------------------------------------------------------------------------
# 1. Generate crisp anti-aliased RGBA PNG icons (64x64 and 256x256)
# ---------------------------------------------------------------------------
function New-RoundedRectPath {
    param([float]$X, [float]$Y, [float]$Width, [float]$Height, [float]$Radius)
    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $d = $Radius * 2
    $path.AddArc($X, $Y, $d, $d, 180, 90)
    $path.AddArc($X + $Width - $d, $Y, $d, $d, 270, 90)
    $path.AddArc($X + $Width - $d, $Y + $Height - $d, $d, $d, 0, 90)
    $path.AddArc($X, $Y + $Height - $d, $d, $d, 90, 90)
    $path.CloseFigure()
    return $path
}

function Render-Agent2ApiIcon {
    param([int]$Size)

    # Render at 4x internal resolution (max 512px) for crisp anti-aliasing
    $canvasSize = [Math]::Max(256, $Size * 2)
    $hi = New-Object System.Drawing.Bitmap($canvasSize, $canvasSize, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($hi)
    try {
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
        $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $g.Clear([System.Drawing.Color]::Transparent)

        $s = [float]$canvasSize
        $pad = $s * 0.05
        $boxW = $s - 2 * $pad
        $radius = $s * 0.22

        # Rounded card background with deep-indigo -> cyan-teal gradient
        $cardPath = New-RoundedRectPath -X $pad -Y $pad -Width $boxW -Height $boxW -Radius $radius
        $bgBrush = [System.Drawing.Drawing2D.LinearGradientBrush]::new(
            [System.Drawing.PointF]::new([float]$pad, [float]$pad),
            [System.Drawing.PointF]::new([float]($s - $pad), [float]($s - $pad)),
            [System.Drawing.Color]::FromArgb(255, 19, 28, 74),
            [System.Drawing.Color]::FromArgb(255, 16, 128, 168)
        )
        $g.FillPath($bgBrush, $cardPath)

        # Soft top-left highlight glow
        $glowPath = [System.Drawing.Drawing2D.GraphicsPath]::new()
        $glowPath.AddEllipse([float]($s * 0.02), [float]($s * 0.02), [float]($s * 0.72), [float]($s * 0.72))
        $glowBrush = [System.Drawing.Drawing2D.PathGradientBrush]::new($glowPath)
        $glowBrush.CenterColor = [System.Drawing.Color]::FromArgb(75, 96, 210, 255)
        $glowBrush.SurroundColors = [System.Drawing.Color[]]@([System.Drawing.Color]::FromArgb(0, 96, 210, 255))
        $g.SetClip($cardPath)
        $g.FillPath($glowBrush, $glowPath)
        $g.ResetClip()

        # Subtle glass border
        $borderPen = [System.Drawing.Pen]::new([System.Drawing.Color]::FromArgb(72, 175, 240, 255), [float]($s * 0.014))
        $g.DrawPath($borderPen, $cardPath)

        # Coordinates: 3 left agent nodes -> central unified gateway hub -> right API arrow
        $leftNodes = [System.Drawing.PointF[]]@(
            [System.Drawing.PointF]::new([float]($s * 0.26), [float]($s * 0.30)),
            [System.Drawing.PointF]::new([float]($s * 0.22), [float]($s * 0.50)),
            [System.Drawing.PointF]::new([float]($s * 0.26), [float]($s * 0.70))
        )
        $hub = [System.Drawing.PointF]::new([float]($s * 0.54), [float]($s * 0.50))
        $outTip = [System.Drawing.PointF]::new([float]($s * 0.80), [float]($s * 0.50))

        # Soft cyan halo behind connection lines
        $haloPen = [System.Drawing.Pen]::new([System.Drawing.Color]::FromArgb(85, 56, 224, 255), [float]($s * 0.075))
        $haloPen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
        $haloPen.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
        foreach ($pt in $leftNodes) {
            $g.DrawLine($haloPen, $pt, $hub)
        }
        $g.DrawLine($haloPen, $hub, $outTip)

        # Crisp routing lines + arrow head
        $linePen = [System.Drawing.Pen]::new([System.Drawing.Color]::FromArgb(245, 226, 248, 255), [float]($s * 0.042))
        $linePen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
        $linePen.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
        foreach ($pt in $leftNodes) {
            $g.DrawLine($linePen, $pt, $hub)
        }
        $g.DrawLine($linePen, $hub, $outTip)
        $g.DrawLine($linePen, $outTip, [System.Drawing.PointF]::new([float]($s * 0.72), [float]($s * 0.415)))
        $g.DrawLine($linePen, $outTip, [System.Drawing.PointF]::new([float]($s * 0.72), [float]($s * 0.585)))

        # Left agent nodes
        $nodeColors = @(
            [System.Drawing.Color]::FromArgb(255, 118, 186, 255),
            [System.Drawing.Color]::FromArgb(255, 72, 238, 228),
            [System.Drawing.Color]::FromArgb(255, 152, 166, 255)
        )
        $rOuter = $s * 0.062
        $rInner = $s * 0.030
        $whiteBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::White)
        for ($i = 0; $i -lt $leftNodes.Count; $i++) {
            $pt = $leftNodes[$i]
            $nb = New-Object System.Drawing.SolidBrush($nodeColors[$i])
            $g.FillEllipse($nb, $pt.X - $rOuter, $pt.Y - $rOuter, $rOuter * 2, $rOuter * 2)
            $g.FillEllipse($whiteBrush, $pt.X - $rInner, $pt.Y - $rInner, $rInner * 2, $rInner * 2)
            $nb.Dispose()
        }

        # Central unified gateway hub (ring + dark core + bright dot)
        $hOuter = $s * 0.118
        $hMid   = $s * 0.082
        $hCore  = $s * 0.045
        $hubRingBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 42, 218, 252))
        $hubMidBrush  = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 16, 36, 86))
        $g.FillEllipse($hubRingBrush, $hub.X - $hOuter, $hub.Y - $hOuter, $hOuter * 2, $hOuter * 2)
        $g.FillEllipse($hubMidBrush,  $hub.X - $hMid,   $hub.Y - $hMid,   $hMid * 2,   $hMid * 2)
        $g.FillEllipse($whiteBrush,   $hub.X - $hCore,  $hub.Y - $hCore,  $hCore * 2,  $hCore * 2)

        $hubRingBrush.Dispose(); $hubMidBrush.Dispose(); $whiteBrush.Dispose()
        $linePen.Dispose(); $haloPen.Dispose(); $borderPen.Dispose()
        $glowBrush.Dispose(); $glowPath.Dispose(); $bgBrush.Dispose(); $cardPath.Dispose()
    } finally {
        $g.Dispose()
    }

    if ($canvasSize -eq $Size) {
        return $hi
    }

    $out = New-Object System.Drawing.Bitmap($Size, $Size, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $go = [System.Drawing.Graphics]::FromImage($out)
    try {
        $go.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
        $go.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $go.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $go.DrawImage($hi, 0, 0, $Size, $Size)
    } finally {
        $go.Dispose()
        $hi.Dispose()
    }
    return $out
}

function Generate-Icons {
    Write-Host "[1/4] Generating crisp PNG icons (64x64 & 256x256)..."
    $uiImgDir = Join-Path $FpkSrc "app\ui\images"
    New-Item -ItemType Directory -Force -Path $uiImgDir | Out-Null

    $bmp64 = Render-Agent2ApiIcon -Size 64
    $bmp256 = Render-Agent2ApiIcon -Size 256
    try {
        $bmp64.Save((Join-Path $FpkSrc "ICON.PNG"), [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp256.Save((Join-Path $FpkSrc "ICON_256.PNG"), [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp64.Save((Join-Path $uiImgDir "icon_64.png"), [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp256.Save((Join-Path $uiImgDir "icon_256.png"), [System.Drawing.Imaging.ImageFormat]::Png)
    } finally {
        $bmp64.Dispose()
        $bmp256.Dispose()
    }
    Write-Host "  Icons generated successfully."
}

# ---------------------------------------------------------------------------
# 2. Helpers: text normalization, validation, and POSIX USTAR tar.gz writer
# ---------------------------------------------------------------------------
$TextExtensions = @(".yaml", ".yml", ".conf", ".js", ".sh", ".json", ".env", ".txt", ".md")
$TextFileNames  = @(
    "manifest", "config", "privilege", "resource", "install",
    "main", "install_init", "install_callback",
    "config_init", "config_callback",
    "upgrade_init", "upgrade_callback",
    "uninstall_init", "uninstall_callback"
)

function Test-IsTextFile {
    param([System.IO.FileInfo]$File)
    return ($TextExtensions -contains $File.Extension.ToLowerInvariant()) -or ($TextFileNames -contains $File.Name)
}

function Test-IsExecutable {
    param([string]$RelPosix)
    return $RelPosix.StartsWith("cmd/") -or $RelPosix.EndsWith(".sh")
}

function Read-NormalizedBytes {
    param([string]$Path)
    $fi = Get-Item -LiteralPath $Path
    $bytes = [System.IO.File]::ReadAllBytes($fi.FullName)
    if (Test-IsTextFile $fi) {
        $text = [System.Text.Encoding]::UTF8.GetString($bytes)
        # Strip UTF-8 BOM if any and normalize to LF
        if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) {
            $text = $text.Substring(1)
        }
        $text = $text.Replace("`r`n", "`n").Replace("`r", "`n")
        return (New-Object System.Text.UTF8Encoding($false)).GetBytes($text)
    }
    return $bytes
}

function Parse-Manifest {
    param([string]$Text)
    $map = @{}
    foreach ($line in ($Text -split "`n")) {
        $trimmed = $line.Trim()
        if ([string]::IsNullOrEmpty($trimmed) -or $trimmed.StartsWith("#")) { continue }
        $idx = $line.IndexOf("=")
        if ($idx -lt 1) { throw "Invalid manifest line: $line" }
        $k = $line.Substring(0, $idx).Trim()
        $v = $line.Substring($idx + 1).Trim()
        $map[$k] = $v
    }
    return $map
}

function Get-PngSize {
    param([string]$Path)
    $raw = [System.IO.File]::ReadAllBytes($Path)
    if ($raw.Length -lt 24 -or $raw[0] -ne 0x89 -or $raw[1] -ne 0x50 -or $raw[2] -ne 0x4E -or $raw[3] -ne 0x47) {
        throw "Not a valid PNG: $Path"
    }
    $w = ([uint32]$raw[16] -shl 24) -bor ([uint32]$raw[17] -shl 16) -bor ([uint32]$raw[18] -shl 8) -bor [uint32]$raw[19]
    $h = ([uint32]$raw[20] -shl 24) -bor ([uint32]$raw[21] -shl 16) -bor ([uint32]$raw[22] -shl 8) -bor [uint32]$raw[23]
    return @($w, $h)
}

function Validate-Source {
    Write-Host "[2/4] Validating FPK source files, JSON configs, Unified Gateway bindings & icons..."
    $required = @(
        "manifest", "ICON.PNG", "ICON_256.PNG",
        "config\privilege", "config\resource",
        "cmd\main",
        "app\ui\config", "app\ui\images\icon_64.png", "app\ui\images\icon_256.png",
        "app\docker\docker-compose.yaml", "app\docker\nginx.conf",
        "app\docker\fnos-shim.js", "app\docker\gateway-entrypoint.sh"
    )
    foreach ($rel in $required) {
        $full = Join-Path $FpkSrc $rel
        if (-not (Test-Path -LiteralPath $full -PathType Leaf)) {
            throw "Missing required file: $full"
        }
    }

    $manifestText = [System.Text.Encoding]::UTF8.GetString((Read-NormalizedBytes (Join-Path $FpkSrc "manifest")))
    $manifest = Parse-Manifest $manifestText
    foreach ($k in @("appname", "version", "display_name", "platform", "source", "desktop_uidir", "desktop_applaunchname")) {
        if (-not $manifest.ContainsKey($k) -or [string]::IsNullOrWhiteSpace($manifest[$k])) {
            throw "manifest missing required field: $k"
        }
    }

    # Validate JSON files
    $jsonPaths = @("config\privilege", "config\resource", "app\ui\config", "wizard\install", "wizard\config")
    $parsed = @{}
    foreach ($rel in $jsonPaths) {
        $p = Join-Path $FpkSrc $rel
        if (Test-Path -LiteralPath $p) {
            $txt = [System.Text.Encoding]::UTF8.GetString((Read-NormalizedBytes $p))
            $parsed[$rel] = $txt | ConvertFrom-Json
        }
    }

    # Cross-check Unified Gateway config <-> manifest <-> nginx.conf
    $launchName = $manifest["desktop_applaunchname"]
    $urlMap = $parsed["app\ui\config"].".url"
    $entry = $urlMap.PSObject.Properties[$launchName].Value
    if ($null -eq $entry) {
        throw "desktop_applaunchname '$launchName' not found in app/ui/config"
    }
    $gwPrefix = [string]$entry.gatewayPrefix
    $gwSocket = [string]$entry.gatewaySocket
    if (-not $gwPrefix.StartsWith("/app/")) { throw "Invalid gatewayPrefix: $gwPrefix" }
    if (-not $gwSocket.EndsWith(".sock"))   { throw "Invalid gatewaySocket: $gwSocket" }

    $nginxText = [System.Text.Encoding]::UTF8.GetString((Read-NormalizedBytes (Join-Path $FpkSrc "app\docker\nginx.conf")))
    if (-not $nginxText.Contains($gwSocket)) { throw "nginx.conf missing socket reference: $gwSocket" }
    if (-not $nginxText.Contains($gwPrefix)) { throw "nginx.conf missing prefix reference: $gwPrefix" }

    # Check icon dimensions
    $iconChecks = @{
        "ICON.PNG"                 = @(64, 64)
        "ICON_256.PNG"             = @(256, 256)
        "app\ui\images\icon_64.png"  = @(64, 64)
        "app\ui\images\icon_256.png" = @(256, 256)
    }
    foreach ($k in $iconChecks.Keys) {
        $dims = Get-PngSize (Join-Path $FpkSrc $k)
        $exp  = $iconChecks[$k]
        if ($dims[0] -ne $exp[0] -or $dims[1] -ne $exp[1]) {
            throw "$k has wrong dimensions $($dims[0])x$($dims[1]), expected $($exp[0])x$($exp[1])"
        }
    }

    Write-Host "  Validation passed (appname=$($manifest['appname']), version=$($manifest['version']), gatewayPrefix=$gwPrefix, gatewaySocket=$gwSocket)."
    return $manifest
}

function Write-TarEntry {
    param(
        [System.IO.Stream]$Stream,
        [string]$ArcName,
        [byte[]]$Data = @(),
        [int]$ModeOctal = 0x1A4, # 0644
        [bool]$IsDir = $false
    )
    $header = New-Object byte[] 512
    $ascii = [System.Text.Encoding]::ASCII

    if ($IsDir -and -not $ArcName.EndsWith("/")) {
        $ArcName = "$ArcName/"
    }

    $nameBytes = $ascii.GetBytes($ArcName)
    if ($nameBytes.Length -gt 100) { throw "Tar entry path too long (>100): $ArcName" }
    [Array]::Copy($nameBytes, 0, $header, 0, $nameBytes.Length)

    $sizeVal  = if ($IsDir) { 0L } else { $Data.LongLength }
    $modeStr  = ([Convert]::ToString($ModeOctal, 8)).PadLeft(7, '0')
    $uidStr   = "0000000"
    $gidStr   = "0000000"
    $sizeStr  = ([Convert]::ToString($sizeVal, 8)).PadLeft(11, '0')
    $mtimeStr = ([Convert]::ToString(1700000000, 8)).PadLeft(11, '0')

    [Array]::Copy($ascii.GetBytes($modeStr),  0, $header, 100, 7)
    [Array]::Copy($ascii.GetBytes($uidStr),   0, $header, 108, 7)
    [Array]::Copy($ascii.GetBytes($gidStr),   0, $header, 116, 7)
    [Array]::Copy($ascii.GetBytes($sizeStr),  0, $header, 124, 11)
    [Array]::Copy($ascii.GetBytes($mtimeStr), 0, $header, 136, 11)

    # Checksum placeholder: 8 spaces
    for ($i = 148; $i -lt 156; $i++) { $header[$i] = 32 }

    $header[156] = if ($IsDir) { [byte][char]'5' } else { [byte][char]'0' }
    [Array]::Copy($ascii.GetBytes("ustar"), 0, $header, 257, 5)
    $header[262] = 0
    [Array]::Copy($ascii.GetBytes("00"),    0, $header, 263, 2)
    [Array]::Copy($ascii.GetBytes("root"),  0, $header, 265, 4)
    [Array]::Copy($ascii.GetBytes("root"),  0, $header, 297, 4)

    $sum = 0
    for ($i = 0; $i -lt 512; $i++) { $sum += [int]$header[$i] }
    $chkStr = ([Convert]::ToString($sum, 8)).PadLeft(6, '0')
    [Array]::Copy($ascii.GetBytes($chkStr), 0, $header, 148, 6)
    $header[154] = 0
    $header[155] = 32

    $Stream.Write($header, 0, 512)
    if (-not $IsDir -and $Data.Length -gt 0) {
        $Stream.Write($Data, 0, $Data.Length)
        $rem = $Data.Length % 512
        if ($rem -ne 0) {
            $pad = New-Object byte[] (512 - $rem)
            $Stream.Write($pad, 0, $pad.Length)
        }
    }
}

function Build-TarGzBytes {
    param([array]$Entries)
    $ms = New-Object System.IO.MemoryStream
    $gz = New-Object System.IO.Compression.GZipStream($ms, [System.IO.Compression.CompressionLevel]::Optimal, $true)
    $emittedDirs = @{}
    try {
        foreach ($e in $Entries) {
            # Ensure parent directory entries exist (POSIX tar compatibility)
            $parts = $e.Name.Split('/')
            if ($parts.Length -gt 1) {
                $prefix = ""
                for ($i = 0; $i -lt $parts.Length - 1; $i++) {
                    $prefix = if ($prefix) { "$prefix/$($parts[$i])" } else { $parts[$i] }
                    if (-not $emittedDirs.ContainsKey($prefix)) {
                        $emittedDirs[$prefix] = $true
                        Write-TarEntry -Stream $gz -ArcName "$prefix/" -ModeOctal 0x1ED -IsDir $true
                    }
                }
            }
            Write-TarEntry -Stream $gz -ArcName $e.Name -Data $e.Data -ModeOctal $e.Mode -IsDir $false
        }
        # Two 512-byte zero blocks mark end-of-archive
        $eof = New-Object byte[] 1024
        $gz.Write($eof, 0, 1024)
    } finally {
        $gz.Dispose()
    }
    return $ms.ToArray()
}

function Read-TarGzEntries {
    param([byte[]]$GzBytes)
    $inMs = New-Object System.IO.MemoryStream(, $GzBytes)
    $gz = New-Object System.IO.Compression.GZipStream($inMs, [System.IO.Compression.CompressionMode]::Decompress)
    $tarMs = New-Object System.IO.MemoryStream
    try {
        $gz.CopyTo($tarMs)
    } finally {
        $gz.Dispose()
        $inMs.Dispose()
    }
    $buf = $tarMs.ToArray()
    $pos = 0
    $result = @{}
    $ascii = [System.Text.Encoding]::ASCII
    while ($pos + 512 -le $buf.Length) {
        $allZero = $true
        for ($i = 0; $i -lt 512; $i++) {
            if ($buf[$pos + $i] -ne 0) { $allZero = $false; break }
        }
        if ($allZero) { break }

        $name = $ascii.GetString($buf, $pos, 100).TrimEnd([char]0)
        $modeOct = $ascii.GetString($buf, $pos + 100, 8).Trim([char]0, ' ')
        $sizeOct = $ascii.GetString($buf, $pos + 124, 12).Trim([char]0, ' ')
        $typeFlag = [char]$buf[$pos + 156]
        $size = if ([string]::IsNullOrWhiteSpace($sizeOct)) { 0L } else { [Convert]::ToInt64($sizeOct, 8) }
        $pos += 512

        $data = New-Object byte[] $size
        if ($size -gt 0) {
            [Array]::Copy($buf, $pos, $data, 0, $size)
        }
        $blocks = [int][Math]::Ceiling($size / 512.0)
        $pos += $blocks * 512

        if ($typeFlag -ne '5') {
            $result[$name] = [PSCustomObject]@{
                Name = $name
                Mode = $modeOct
                Size = $size
                Data = $data
            }
        }
    }
    return $result
}

function Get-Md5Hex {
    param([byte[]]$Data)
    $md5 = [System.Security.Cryptography.MD5]::Create()
    try {
        $hash = $md5.ComputeHash($Data)
        return ([BitConverter]::ToString($hash).Replace("-", "").ToLowerInvariant())
    } finally {
        $md5.Dispose()
    }
}

# ---------------------------------------------------------------------------
# 3. Build .fpk
# ---------------------------------------------------------------------------
Generate-Icons
$manifest = Validate-Source

$appname = $manifest["appname"]
$version = $manifest["version"]
if ([string]::IsNullOrWhiteSpace($OutputPath)) {
    $OutputPath = Join-Path $DistDir "$appname-$version.fpk"
}
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $OutputPath) | Out-Null

Write-Host "[3/4] Building $OutputPath..."

# 3a. Pack fpk/app/* -> app.tgz
$appDir = Join-Path $FpkSrc "app"
$appEntries = @()
Get-ChildItem -LiteralPath $appDir -Recurse -File | Sort-Object FullName | ForEach-Object {
    $rel = $_.FullName.Substring($appDir.Length + 1).Replace('\', '/')
    $mode = if (Test-IsExecutable $rel) { 0x1ED } else { 0x1A4 } # 0755 / 0644
    $appEntries += [PSCustomObject]@{
        Name = $rel
        Data = (Read-NormalizedBytes $_.FullName)
        Mode = $mode
    }
}
$appTgzBytes = Build-TarGzBytes -Entries $appEntries
$checksum = Get-Md5Hex -Data $appTgzBytes

# 3b. Inject checksum into manifest
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$manifestRaw = $utf8NoBom.GetString((Read-NormalizedBytes (Join-Path $FpkSrc "manifest")))
$lines = $manifestRaw.TrimEnd("`n") -split "`n"
$updated = @()
$hasChecksum = $false
foreach ($line in $lines) {
    if ($line.Trim().StartsWith("checksum=")) {
        $updated += "checksum=$checksum"
        $hasChecksum = $true
    } else {
        $updated += $line
    }
}
if (-not $hasChecksum) {
    $updated += "checksum=$checksum"
}
$manifestBytes = $utf8NoBom.GetBytes(($updated -join "`n") + "`n")

# 3c. Assemble outer .fpk
$outerEntries = @(
    [PSCustomObject]@{ Name = "manifest";     Data = $manifestBytes; Mode = 0x1A4 },
    [PSCustomObject]@{ Name = "app.tgz";      Data = $appTgzBytes;   Mode = 0x1A4 },
    [PSCustomObject]@{ Name = "ICON.PNG";     Data = [System.IO.File]::ReadAllBytes((Join-Path $FpkSrc "ICON.PNG"));     Mode = 0x1A4 },
    [PSCustomObject]@{ Name = "ICON_256.PNG"; Data = [System.IO.File]::ReadAllBytes((Join-Path $FpkSrc "ICON_256.PNG")); Mode = 0x1A4 }
)

foreach ($folder in @("cmd", "config", "wizard")) {
    $dir = Join-Path $FpkSrc $folder
    if (Test-Path -LiteralPath $dir -PathType Container) {
        Get-ChildItem -LiteralPath $dir -Recurse -File | Sort-Object FullName | ForEach-Object {
            $rel = $_.FullName.Substring($FpkSrc.Length + 1).Replace('\', '/')
            $mode = if (Test-IsExecutable $rel) { 0x1ED } else { 0x1A4 }
            $outerEntries += [PSCustomObject]@{
                Name = $rel
                Data = (Read-NormalizedBytes $_.FullName)
                Mode = $mode
            }
        }
    }
}

$fpkBytes = Build-TarGzBytes -Entries $outerEntries
[System.IO.File]::WriteAllBytes($OutputPath, $fpkBytes)

# ---------------------------------------------------------------------------
# 4. Post-build verification
# ---------------------------------------------------------------------------
Write-Host "[4/4] Verifying generated .fpk integrity, permissions, checksum & LF line endings..."
$outerMap = Read-TarGzEntries -GzBytes ([System.IO.File]::ReadAllBytes($OutputPath))

foreach ($req in @("manifest", "app.tgz", "ICON.PNG", "ICON_256.PNG", "cmd/main", "config/privilege", "config/resource")) {
    if (-not $outerMap.ContainsKey($req)) { throw "Outer archive missing: $req" }
}

$mData = $outerMap["manifest"].Data
if ([Array]::IndexOf($mData, [byte]13) -ge 0) { throw "manifest contains CR byte!" }
$mParsed = Parse-Manifest ($utf8NoBom.GetString($mData))

$actualMd5 = Get-Md5Hex -Data $outerMap["app.tgz"].Data
if ($mParsed["checksum"] -ne $actualMd5) {
    throw "Checksum mismatch! manifest=$($mParsed['checksum']) actual=$actualMd5"
}

foreach ($k in $outerMap.Keys) {
    if ($k.StartsWith("cmd/")) {
        $entry = $outerMap[$k]
        if (-not $entry.Mode.EndsWith("755")) { throw "$k is not 0755 (mode=$($entry.Mode))" }
        if ([Array]::IndexOf($entry.Data, [byte]13) -ge 0) { throw "$k contains CR byte!" }
    }
}

$innerMap = Read-TarGzEntries -GzBytes $outerMap["app.tgz"].Data
foreach ($req in @("ui/config", "ui/images/icon_64.png", "ui/images/icon_256.png", "docker/docker-compose.yaml", "docker/nginx.conf", "docker/fnos-shim.js", "docker/gateway-entrypoint.sh")) {
    if (-not $innerMap.ContainsKey($req)) { throw "Inner app.tgz missing: $req" }
}
if (-not $innerMap["docker/gateway-entrypoint.sh"].Mode.EndsWith("755")) {
    throw "docker/gateway-entrypoint.sh is not 0755 (mode=$($innerMap['docker/gateway-entrypoint.sh'].Mode))"
}
foreach ($lfCheck in @("ui/config", "docker/docker-compose.yaml", "docker/nginx.conf", "docker/fnos-shim.js", "docker/gateway-entrypoint.sh")) {
    if ([Array]::IndexOf($innerMap[$lfCheck].Data, [byte]13) -ge 0) {
        throw "Inner file $lfCheck contains CR byte!"
    }
}

Write-Host ""
Write-Host "SUCCESS! Built and verified:" -ForegroundColor Green
Write-Host "  File     : $OutputPath"
Write-Host "  Size     : $($fpkBytes.Length) bytes"
Write-Host "  app.tgz  : MD5=$actualMd5 ($($appTgzBytes.Length) bytes)"
Write-Host "  Outer    : $(($outerMap.Keys | Sort-Object) -join ', ')"
Write-Host "  app.tgz  : $(($innerMap.Keys | Sort-Object) -join ', ')"
