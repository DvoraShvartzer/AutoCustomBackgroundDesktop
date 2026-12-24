# Shows a running clock on the desktop, over the card that daily_run.ps1 drew on the
# wallpaper: the days, hours, minutes and seconds until the event. It is a small window
# below all other windows, which mouse clicks pass through. daily_run.ps1 starts it when
# wallpaper.liveClock is true in config.json, replacing the one from the day before. It
# ends by itself when the app is removed; the wallpaper under it is complete without it.

$ErrorActionPreference = 'Stop'
$AppDir = Split-Path $PSScriptRoot
$LogFile = Join-Path $AppDir 'logs\live_clock.log'
# A process' current folder cannot be deleted.
[Environment]::CurrentDirectory = $env:WINDIR
Set-Location $env:WINDIR

function Write-Log([string]$Message) {
    try { Add-Content -LiteralPath $LogFile -Value ('[{0:yyyy-MM-dd HH:mm:ss}] {1}' -f (Get-Date), $Message) -Encoding UTF8 } catch { }
}

function Get-Stamp {
    # Changes when the app is installed again; empty when it was removed.
    try { return [string][IO.File]::GetCreationTimeUtc($PSCommandPath).Ticks + [IO.File]::Exists($PSCommandPath) } catch { return '' }
}

function Set-Card {
    # Draws the card for the current screen and moves the window over it.
    $script:Screen = [Windows.Forms.Screen]::PrimaryScreen.Bounds
    $wallpaper = $Config.wallpaper
    if ($script:Card) { $script:Card.Picture.Dispose() }
    $script:Card = New-LiveCard $Screen.Width $Screen.Height $wallpaper.text.Replace('{days}', '0') $wallpaper.title $wallpaper.names ([datetime]$wallpaper.targetDate)
    $Window.SetBounds($Screen.X + $Card.Left, $Screen.Y + $Card.Top, $Card.Width, $Card.Height)
}

function Update-Clock {
    $now = Get-Date
    if ($now.Second -eq $script:LastSecond) { return }
    $script:LastSecond = $now.Second
    if ((Get-Stamp) -ne $Stamp) {
        $script:Ended = $true
        $Window.Close()
        return
    }
    if ([Windows.Forms.Screen]::PrimaryScreen.Bounds -ne $script:Screen) { Set-Card }
    $Window.SetPicture((Get-LiveCardPicture $script:Card ($EventTime - $now)))
}

try {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -TypeDefinition @'
using System;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Windows.Forms;

public class DesktopClockWindow : Form {
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindow(string className, string title);
    [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")] static extern IntPtr SetWindowLongPtr(IntPtr window, int index, IntPtr value);
    [DllImport("user32.dll", EntryPoint = "SetWindowLongW")] static extern int SetWindowLong(IntPtr window, int index, int value);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr window, IntPtr after, int x, int y, int width, int height, uint flags);
    [DllImport("user32.dll")] static extern bool SetLayeredWindowAttributes(IntPtr window, uint key, byte alpha, uint flags);

    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr window);

    Bitmap picture;

    public DesktopClockWindow() {
        FormBorderStyle = FormBorderStyle.None;
        StartPosition = FormStartPosition.Manual;
        AutoScaleMode = AutoScaleMode.None;
        ShowInTaskbar = false;
        DoubleBuffered = true;
        BackColor = Color.FromArgb(12, 10, 6);
    }

    protected override bool ShowWithoutActivation { get { return true; } }

    protected override CreateParams CreateParams {
        get {
            CreateParams result = base.CreateParams;
            // NOACTIVATE, LAYERED, TOOLWINDOW, TRANSPARENT: never focused, not in Alt+Tab,
            // and clicks go to the desktop under it.
            result.ExStyle |= 0x08000000 | 0x00080000 | 0x00000080 | 0x00000020;
            return result;
        }
    }

    // Returns whether the window is visible.
    public bool PutOnDesktop() {
        SetLayeredWindowAttributes(Handle, 0, 255, 2);
        // Owned by the desktop, it stays visible after "Show desktop" (Win+D).
        IntPtr desktop = FindWindow("Progman", null);
        if (desktop != IntPtr.Zero) {
            if (IntPtr.Size == 8) SetWindowLongPtr(Handle, -8, desktop);
            else SetWindowLong(Handle, -8, desktop.ToInt32());
        }
        // To the bottom, without moving, resizing, activating or reordering the owner. It
        // also shows the window: Windows can ignore the first time a hidden process does.
        SetWindowPos(Handle, new IntPtr(1), 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0010 | 0x0040 | 0x0200);
        return IsWindowVisible(Handle);
    }

    public void SetPicture(Bitmap next) {
        Bitmap last = picture;
        picture = next;
        Invalidate();
        if (last != null) last.Dispose();
    }

    protected override void OnPaint(PaintEventArgs e) {
        if (picture != null) e.Graphics.DrawImage(picture, new Rectangle(0, 0, picture.Width, picture.Height));
    }
}
'@
    # Before any window: the card must be drawn in real pixels, or Windows would blur it.
    [DesktopClockWindow]::SetProcessDPIAware() | Out-Null
    Import-Module "$PSScriptRoot/Modules/Image.psm1"

    $Stamp = Get-Stamp
    $Config = Get-Content -LiteralPath "$PSScriptRoot\config.json" -Raw -Encoding UTF8 | ConvertFrom-Json
    $EventTime = [datetime]$Config.wallpaper.targetDate
    if ($Config.wallpaper.eventTime) { $EventTime += [timespan]$Config.wallpaper.eventTime }
    $Card = $null
    $Screen = $null
    $LastSecond = -1
    $Ended = $false

    $Window = [DesktopClockWindow]::new()
    Set-Card
    Update-Clock
    $Window.add_Shown({
            if ($Window.PutOnDesktop()) { Write-Log "Shown at $($Window.Bounds)." }
            else { Write-Log 'Windows did not show the window.' }
        })
    $timer = [Windows.Forms.Timer]::new()
    $timer.Interval = 200
    $timer.add_Tick({
            try { Update-Clock }
            catch {
                Write-Log "Failed: $_"
                $script:Ended = $true
                $Window.Close()
            }
        })
    $timer.Start()
    [Windows.Forms.Application]::Run($Window)
    $timer.Stop()

    # Windows closes the window when the desktop (explorer.exe) restarts: start again.
    if (-not $Ended -and -not [Environment]::HasShutdownStarted) {
        Start-Sleep -Seconds 10
        if ((Get-Stamp) -eq $Stamp) {
            Write-Log 'The window was closed; starting again.'
            Start-Process powershell.exe -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
        }
    }
}
catch {
    Write-Log "Failed: $_"
    exit 1
}
