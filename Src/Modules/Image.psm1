# Draws the wallpaper: the base image, with a black and gold card beside it that shows the
# countdown. New-LiveCard and Get-LiveCardPicture draw the same card with a running clock,
# for live_clock.ps1. Hebrew is escaped here, so the file is plain ASCII.

Add-Type -AssemblyName System.Drawing

$MaxPixels = 120000000
$FontDir = Join-Path $PSScriptRoot 'fonts'

$Gold = [Drawing.Color]::FromArgb(232, 200, 120)
$LightGold = [Drawing.Color]::FromArgb(246, 230, 190)
$Cream = [Drawing.Color]::FromArgb(249, 234, 208)
$Muted = [Drawing.Color]::FromArgb(196, 173, 132)
$Dark = [Drawing.Color]::FromArgb(12, 10, 6)

# Sizes are for a wallpaper 2160 pixels high.
$CanvasHeight = 2160
$CardWidth = 760
$CardMargin = 70
$ClockLabels = [regex]::Unescape('\u05e9\u05e2\u05d5\u05ea'), [regex]::Unescape('\u05d3\u05e7\u05d5\u05ea'), [regex]::Unescape('\u05e9\u05e0\u05d9\u05d5\u05ea')   # hours, minutes, seconds

function Test-ImageBytes([byte[]]$Bytes) {
    # True when the bytes are a readable image of a reasonable size.
    $stream = [IO.MemoryStream]::new($Bytes)
    try {
        $image = [Drawing.Image]::FromStream($stream, $false, $true)
        try { return [long]$image.Width * $image.Height -le $MaxPixels } finally { $image.Dispose() }
    }
    catch { return $false }
    finally { $stream.Dispose() }
}

function Get-ScreenRatio {
    # Width / height of the main screen, so Windows does not crop the wallpaper.
    try {
        Add-Type -AssemblyName System.Windows.Forms
        $screen = [Windows.Forms.Screen]::PrimaryScreen.Bounds
        return [Math]::Min(2.4, [Math]::Max(1.3, [double]($screen.Width / $screen.Height)))
    }
    catch { return 16 / 9 }
}

function Get-Font([string]$File, [string]$Fallback) {
    # A font from the fonts folder, or a Windows one if it cannot be loaded. The collection
    # must stay alive as long as the font is used.
    $collection = [Drawing.Text.PrivateFontCollection]::new()
    try {
        # Through memory, which is never freed: a font loaded from its file would keep the
        # file locked while the live clock runs, and the app folder could not be deleted.
        $bytes = [IO.File]::ReadAllBytes((Join-Path $FontDir $File))
        $memory = [Runtime.InteropServices.Marshal]::AllocCoTaskMem($bytes.Length)
        [Runtime.InteropServices.Marshal]::Copy($bytes, 0, $memory, $bytes.Length)
        $collection.AddMemoryFont($memory, $bytes.Length)
        $family = $collection.Families[0]
    }
    catch { $family = [Drawing.FontFamily]::new($Fallback) }
    $style = [Drawing.FontStyle]'Regular', [Drawing.FontStyle]'Bold' | Where-Object { $family.IsStyleAvailable($_) } | Select-Object -First 1
    return @{ Family = $family; Style = $style; Collection = $collection }
}

function New-Gradient([Drawing.RectangleF]$Area, [Drawing.Color]$From, [Drawing.Color]$To, [single]$Angle) {
    $brush = [Drawing.Drawing2D.LinearGradientBrush]::new($Area, $From, $To, $Angle)
    $brush.WrapMode = 'TileFlipXY'
    return $brush
}

function Get-HebrewDate([datetime]$Date) {
    # Empty for a date that Windows' Hebrew calendar does not cover (it ends in 2239).
    $culture = [Globalization.CultureInfo]::new('he-IL')
    $culture.DateTimeFormat.Calendar = [Globalization.HebrewCalendar]::new()
    try { return $Date.ToString('dd MMMM yyyy', $culture) } catch { return '' }
}

function Write-Text($Graphics, [string]$Text, $Font, [single]$Size, [single]$X, [single]$Y, [single]$MaxWidth, [switch]$Golden, [Drawing.Color]$Color, [switch]$Steady) {
    # Draws one line centered on (X, Y), smaller if it is wider than MaxWidth. -Steady keeps
    # changing digits on one baseline.
    $format = [Drawing.StringFormat]::new([Drawing.StringFormatFlags]'DirectionRightToLeft, NoWrap')
    $path = [Drawing.Drawing2D.GraphicsPath]::new([Drawing.Drawing2D.FillMode]'Winding')
    $matrix = [Drawing.Drawing2D.Matrix]::new()
    $brush = $null
    try {
        $path.AddString($Text, $Font.Family, [int]$Font.Style, $Size, [Drawing.PointF]::new(0, 0), $format)
        $box = $path.GetBounds()
        if ($box.Width -le 0 -or $box.Height -le 0) { return }
        if ($Steady) {
            $sample = [Drawing.Drawing2D.GraphicsPath]::new()
            $sample.AddString('0', $Font.Family, [int]$Font.Style, $Size, [Drawing.PointF]::new(0, 0), $format)
            $zero = $sample.GetBounds()
            $sample.Dispose()
            $box = [Drawing.RectangleF]::new($box.X, $zero.Y, $box.Width, $zero.Height)
        }
        $scale = [Math]::Min([double]1, [double]($MaxWidth / $box.Width))   # [double]: with an [int], Min rounds
        $matrix.Translate($X, $Y)
        $matrix.Scale($scale, $scale)
        $matrix.Translate(-($box.X + $box.Width / 2), -($box.Y + $box.Height / 2))
        $path.Transform($matrix)
        $brush = if ($Golden) { New-Gradient $path.GetBounds() $Gold $LightGold 30 } else { [Drawing.SolidBrush]::new($Color) }
        $Graphics.FillPath($brush, $path)
    }
    finally { foreach ($item in $brush, $matrix, $path, $format) { if ($item) { $item.Dispose() } } }
}

function Write-Rings($Graphics, [single]$X, [single]$Y) {
    # Two wedding rings, with a small diamond on the left one.
    $pen = [Drawing.Pen]::new($Gold, 7)
    $brush = [Drawing.SolidBrush]::new($Gold)
    try {
        $Graphics.DrawEllipse($pen, $X - 74, $Y - 34, 88, 88)
        $Graphics.DrawEllipse($pen, $X - 14, $Y - 34, 88, 88)
        $Graphics.FillPolygon($brush, [Drawing.PointF[]]@(
                [Drawing.PointF]::new($X - 30, $Y - 38), [Drawing.PointF]::new($X - 50, $Y - 58)
                [Drawing.PointF]::new($X - 40, $Y - 70), [Drawing.PointF]::new($X - 20, $Y - 70)
                [Drawing.PointF]::new($X - 10, $Y - 58)))
    }
    finally { $pen.Dispose(); $brush.Dispose() }
}

function Write-Divider($Graphics, [single]$X, [single]$Y) {
    # A diamond between two lines that fade out.
    $clear = [Drawing.Color]::FromArgb(0, $Gold)
    $left = New-Gradient ([Drawing.RectangleF]::new($X - 230, $Y - 2, 190, 4)) $clear $Gold 0
    $right = New-Gradient ([Drawing.RectangleF]::new($X + 40, $Y - 2, 190, 4)) $Gold $clear 0
    $brush = [Drawing.SolidBrush]::new($Gold)
    try {
        $Graphics.FillRectangle($left, $X - 228, $Y - 1.5, 186, 3)
        $Graphics.FillRectangle($right, $X + 42, $Y - 1.5, 186, 3)
        $Graphics.FillPolygon($brush, [Drawing.PointF[]]@(
                [Drawing.PointF]::new($X, $Y - 15), [Drawing.PointF]::new($X + 15, $Y)
                [Drawing.PointF]::new($X, $Y + 15), [Drawing.PointF]::new($X - 15, $Y)))
    }
    finally { $left.Dispose(); $right.Dispose(); $brush.Dispose() }
}

function Write-Frame($Graphics, [Drawing.RectangleF]$Area, [Drawing.Color]$From, [Drawing.Color]$To, [single]$Gap) {
    # A filled box with a double gold border.
    $fill = New-Gradient $Area $From $To 75
    $outer = [Drawing.Pen]::new([Drawing.Color]::FromArgb(190, $Gold), 4)
    $inner = [Drawing.Pen]::new([Drawing.Color]::FromArgb(90, $Gold), 2)
    try {
        $Graphics.FillRectangle($fill, $Area)
        $Graphics.DrawRectangle($outer, $Area.X, $Area.Y, $Area.Width, $Area.Height)
        $Graphics.DrawRectangle($inner, $Area.X + $Gap, $Area.Y + $Gap, $Area.Width - 2 * $Gap, $Area.Height - 2 * $Gap)
    }
    finally { $fill.Dispose(); $outer.Dispose(); $inner.Dispose() }
}

function Write-Picture($Graphics, $Source, [int]$Width, [int]$Height) {
    # Draws the picture in the area at the left and fades its right edge into the dark
    # background. Its sides are never cut (beyond 3%): on a narrower screen it keeps its
    # full width at the top, and its bottom fades out too.
    $scale = [double]($Width / $Source.Width)
    $cover = [double]($Height / $Source.Height)
    if ($cover -gt $scale -and $cover -le $scale * 1.03) { $scale = $cover }
    $drawnWidth = $Source.Width * $scale
    $drawnHeight = $Source.Height * $scale
    $left = ($Width - $drawnWidth) / 2
    $top = [Math]::Min([double]0, [double](($Height - $drawnHeight) / 4))   # cut less at the top, where the heads are
    $bottom = [int][Math]::Min([double]$Height, [double]($top + $drawnHeight))

    $fadeSize = 240
    $clear = [Drawing.Color]::FromArgb(0, $Dark)
    $attributes = [Drawing.Imaging.ImageAttributes]::new()
    $solid = [Drawing.SolidBrush]::new($Dark)
    $side = New-Gradient ([Drawing.RectangleF]::new($Width - $fadeSize, 0, $fadeSize, $Height)) $clear $Dark 0
    $under = New-Gradient ([Drawing.RectangleF]::new(0, $bottom - $fadeSize, $Width, $fadeSize)) $clear $Dark 90
    try {
        $Graphics.SetClip([Drawing.Rectangle]::new(0, 0, $Width, $Height))
        # Mirrored and 3 pixels larger on each side, so the edges do not blend with the background.
        $attributes.SetWrapMode([Drawing.Drawing2D.WrapMode]'TileFlipXY')
        $area = [Drawing.Rectangle]::new([int]$left - 3, [int]$top - 3, [int]$drawnWidth + 6, [int]$drawnHeight + 6)
        $Graphics.DrawImage($Source, $area, 0, 0, $Source.Width, $Source.Height, [Drawing.GraphicsUnit]'Pixel', $attributes)
        $Graphics.FillRectangle($side, $Width - $fadeSize + 2, 0, $fadeSize - 4, $Height)
        $Graphics.FillRectangle($solid, $Width - 4, 0, 8, $Height)
        if ($bottom -lt $Height) {
            $Graphics.FillRectangle($under, 0, $bottom - $fadeSize + 2, $Width, $fadeSize - 4)
            $Graphics.FillRectangle($solid, 0, $bottom - 4, $Width, $Height - $bottom + 8)
        }
    }
    finally {
        $Graphics.ResetClip()
        foreach ($item in $attributes, $solid, $side, $under) { $item.Dispose() }
    }
}

function Split-CountdownText([string]$Text) {
    # The words before the number, the number, and the words after it.
    $before, $number, $after = '', '', $Text
    if ($Text -match '^(.*?)(\d+)(.*)$') { $before, $number, $after = $Matches[1], $Matches[2], $Matches[3] }
    return @{ Before = $before.Trim(' .'.ToCharArray()); Number = $number; After = $after.Trim(' .'.ToCharArray()) }
}

function Write-Card($Graphics, [single]$X, $Fonts, $Words, [string]$Title, [string]$Names, $Date, [switch]$Live) {
    # Draws the card centered on X. With -Live it adds a row for hours, minutes and seconds
    # and leaves the numbers out. Returns the card's area and where each number goes.
    $textWidth = $CardWidth - 130
    $slots = @{}
    # The card's rows, from the top: the space each one takes, and how it is drawn.
    $rows = @(
        @{ Height = 170; Draw = { param($y) Write-Rings $Graphics $X $y } }
        if ($Title) { @{ Height = 90; Draw = { param($y) Write-Text $Graphics $Title $Fonts.Regular 50 $X $y $textWidth -Color $Muted } } }
        if ($Names) { @{ Height = 170; Draw = { param($y) Write-Text $Graphics $Names $Fonts.Heavy 116 $X $y 590 -Golden } } }
        if ($Words.Before) { @{ Height = 110; Draw = { param($y) Write-Text $Graphics $Words.Before $Fonts.Regular 58 $X $y $textWidth -Color $Cream } } }
        if ($Words.Number) {
            @{
                Height = 440
                Draw   = {
                    param($y)
                    $tile = [Drawing.RectangleF]::new($X - 240, $y - 200, 480, 400)
                    Write-Frame $Graphics $tile ([Drawing.Color]::FromArgb(38, 30, 18)) ([Drawing.Color]::FromArgb(5, 4, 2)) 12
                    $slots.Days = @{ X = $X; Y = $y; Size = 340; MaxWidth = 360 }
                    if (-not $Live) { Write-Text $Graphics $Words.Number $Fonts.Heavy 340 $X $y 360 -Golden }
                }
            }
        }
        if ($Words.After) { @{ Height = 120; Draw = { param($y) Write-Text $Graphics $Words.After $Fonts.Regular 66 $X $y $textWidth -Color $Cream } } }
        if ($Live) {
            @{
                Height = 240
                Draw   = {
                    param($y)
                    foreach ($index in 0, 1, 2) {
                        $center = $X + ($index - 1) * 210
                        $tile = [Drawing.RectangleF]::new($center - 92, $y - 100, 184, 140)
                        Write-Frame $Graphics $tile ([Drawing.Color]::FromArgb(38, 30, 18)) ([Drawing.Color]::FromArgb(5, 4, 2)) 8
                        Write-Text $Graphics $ClockLabels[$index] $Fonts.Regular 42 $center ($y + 74) 184 -Color $Muted
                        $slots[('Hours', 'Minutes', 'Seconds')[$index]] = @{ X = $center; Y = $y - 30; Size = 96; MaxWidth = 160 }
                    }
                }
            }
        }
        if ($Date) {
            @{ Height = 110; Draw = { param($y) Write-Divider $Graphics $X $y } }
            @{ Height = 110; Draw = { param($y) Write-Text $Graphics (Get-HebrewDate $Date) $Fonts.Heavy 68 $X $y $textWidth -Color $Cream } }
            @{ Height = 70; Draw = { param($y) Write-Text $Graphics $Date.ToString('dd.MM.yyyy', [Globalization.CultureInfo]::InvariantCulture) $Fonts.Regular 44 $X $y $textWidth -Color $Muted } }
        }
    )

    $rowsHeight = ($rows | ForEach-Object { $_.Height } | Measure-Object -Sum).Sum
    $top = ($CanvasHeight - $rowsHeight) / 2
    $card = [Drawing.RectangleF]::new($X - $CardWidth / 2, $top - 70, $CardWidth, $rowsHeight + 140)
    Write-Frame $Graphics $card ([Drawing.Color]::FromArgb(34, 28, 18)) ([Drawing.Color]::FromArgb(18, 15, 9)) 16
    foreach ($row in $rows) {
        & $row.Draw ($top + $row.Height / 2)
        $top += $row.Height
    }
    return @{ Area = $card; Slots = $slots }
}

function Get-CardFonts {
    return @{ Regular = Get-Font 'Rubik-Regular.ttf' 'Segoe UI'; Heavy = Get-Font 'Rubik-ExtraBold.ttf' 'Arial' }
}

function Set-DrawingQuality($Graphics) {
    $Graphics.SmoothingMode = 'AntiAlias'
    $Graphics.InterpolationMode = 'HighQualityBicubic'
    $Graphics.PixelOffsetMode = 'HighQuality'
}

function Export-CountdownImage([string]$BasePath, [string]$OutputPath, [string]$Text, [string]$Title, [string]$Names, $Date) {
    # Saves a PNG of the screen's proportions: the picture, and the card beside it. The
    # number in $Text is drawn large, with the words before and after it around it.
    # $Title, $Names and $Date (the target date) are optional.
    $width = [int]($CanvasHeight * (Get-ScreenRatio))
    $source = [Drawing.Image]::FromFile($BasePath)
    $bitmap = $null
    $graphics = $null
    try {
        $bitmap = [Drawing.Bitmap]::new($width, $CanvasHeight)
        $graphics = [Drawing.Graphics]::FromImage($bitmap)
        Set-DrawingQuality $graphics
        $graphics.Clear($Dark)
        Write-Picture $graphics $source ($width - $CardWidth - $CardMargin) $CanvasHeight
        Write-Card $graphics ($width - $CardMargin - $CardWidth / 2) (Get-CardFonts) (Split-CountdownText $Text) $Title $Names $Date | Out-Null
        $bitmap.Save($OutputPath, [Drawing.Imaging.ImageFormat]::Png)
    }
    finally {
        foreach ($item in $graphics, $bitmap, $source) { if ($item) { $item.Dispose() } }
    }
}

function New-LiveCard([int]$ScreenWidth, [int]$ScreenHeight, [string]$Text, [string]$Title, [string]$Names, $Date) {
    # The card with the clock's empty boxes, in the size and place that cover the
    # wallpaper's card on this screen. $Text is as in Export-CountdownImage.
    $scale = [double]($ScreenHeight / $CanvasHeight)
    $border = 6
    $width = [int][Math]::Ceiling(($CardWidth + 2 * $border) * $scale)
    $left = $ScreenWidth - [int][Math]::Floor(($CardMargin - $border) * $scale) - $width
    $fonts = Get-CardFonts
    $words = Split-CountdownText $Text

    # Drawn on a strip of the screen's height, then cut to the card.
    $strip = [Drawing.Bitmap]::new($width, $ScreenHeight)
    $graphics = [Drawing.Graphics]::FromImage($strip)
    try {
        Set-DrawingQuality $graphics
        $graphics.Clear($Dark)
        $graphics.ScaleTransform($scale, $scale)
        $card = Write-Card $graphics ($CardWidth / 2 + $border) $fonts $words $Title $Names $Date -Live
        $top = [int][Math]::Floor(($card.Area.Y - $border) * $scale)
        $height = [int][Math]::Ceiling(($card.Area.Height + 2 * $border) * $scale)
        $picture = $strip.Clone([Drawing.Rectangle]::new(0, $top, $width, $height), $strip.PixelFormat)
    }
    finally { $graphics.Dispose(); $strip.Dispose() }
    return @{ Left = $left; Top = $top; Width = $width; Height = $height; Scale = $scale; Picture = $picture; Fonts = $fonts; Slots = $card.Slots }
}

function Get-LiveCardPicture($Card, [timespan]$Remaining) {
    # A new bitmap of the card with the time that remains.
    if ($Remaining -lt [timespan]::Zero) { $Remaining = [timespan]::Zero }
    $values = @{
        Days    = [string]$Remaining.Days
        Hours   = '{0:00}' -f $Remaining.Hours
        Minutes = '{0:00}' -f $Remaining.Minutes
        Seconds = '{0:00}' -f $Remaining.Seconds
    }
    $picture = [Drawing.Bitmap]::new($Card.Picture)
    $graphics = [Drawing.Graphics]::FromImage($picture)
    try {
        Set-DrawingQuality $graphics
        $graphics.TranslateTransform(0, -$Card.Top)
        $graphics.ScaleTransform($Card.Scale, $Card.Scale)
        foreach ($name in $Card.Slots.Keys) {
            $slot = $Card.Slots[$name]
            Write-Text $graphics $values[$name] $Card.Fonts.Heavy $slot.Size $slot.X $slot.Y $slot.MaxWidth -Golden -Steady
        }
    }
    finally { $graphics.Dispose() }
    return $picture
}

Export-ModuleMember -Function Test-ImageBytes, Export-CountdownImage, New-LiveCard, Get-LiveCardPicture
