# End-to-end test on a disposable Windows machine (the CI runner). It runs the built
# install.exe and uninstall.exe for the signed-in user, without administrator rights as a
# double-click would, clicks through their windows and takes screenshots of them, so it
# changes that user's wallpaper, tasks and profile. Never run it on your own computer.
param(
    [Parameter(Mandatory)][string]$Repository,    # owner/name, for the install from GitHub
    [Parameter(Mandatory)][string]$Branch,
    [Parameter(Mandatory)][string]$ExeDir,        # built by scripts/build_exe.ps1
    [Parameter(Mandatory)][string]$ScreenshotDir
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Windows.Forms, System.Drawing, System.IO.Compression.FileSystem
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class E2EMouse {
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] static extern void mouse_event(uint flags, uint x, uint y, uint data, UIntPtr extra);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
    public static void Click(int x, int y) {
        SetCursorPos(x, y);
        mouse_event(2, 0, 0, 0, UIntPtr.Zero);
        mouse_event(4, 0, 0, 0, UIntPtr.Zero);
    }
}
'@

$RepoRoot = Split-Path $PSScriptRoot
Import-Module "$RepoRoot\Src\Modules\Crypto.psm1"
$AccessKey = 'e2e-access-key-2468'
$AppDir = Join-Path $env:APPDATA '.wallpaper_countdown'
$Sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$TaskName = "ChangeWallpaperEveryDay-$Sid"
$InstallLog = Join-Path $env:USERPROFILE 'AppData\Local\Temp\wallpaper_countdown_install.log'
$UninstallLog = Join-Path $env:TEMP 'wallpaper_countdown_uninstall.log'
# The windows' Hebrew texts, escaped so that this file is plain ASCII: Windows PowerShell
# misreads Hebrew in a file that lost its UTF-8 BOM.
$Label = @{
    InstallTitle = [regex]::Unescape('\u05d4\u05ea\u05e7\u05e0\u05ea \u05e9\u05e2\u05d5\u05df \u05d4\u05e1\u05e4\u05d9\u05e8\u05d4 \u05dc\u05d0\u05d7\u05d5\u05e8')
    UninstallTitle = [regex]::Unescape('\u05d4\u05e1\u05e8\u05ea \u05e9\u05e2\u05d5\u05df \u05d4\u05e1\u05e4\u05d9\u05e8\u05d4 \u05dc\u05d0\u05d7\u05d5\u05e8')
    Close = [regex]::Unescape('\u05e1\u05d2\u05d9\u05e8\u05d4')
    Next = [regex]::Unescape('\u05d4\u05d1\u05d0')
    LockScreen = [regex]::Unescape('\u05de\u05e1\u05da \u05d4\u05e0\u05e2\u05d9\u05dc\u05d4')
    Install = [regex]::Unescape('\u05d4\u05ea\u05e7\u05e0\u05d4')
    Finish = [regex]::Unescape('\u05e1\u05d9\u05d5\u05dd')
    Uninstall = [regex]::Unescape('\u05d4\u05e1\u05e8\u05d4')
    SettingsSubtitle = [regex]::Unescape('\u05de\u05ea\u05d9 \u05d5\u05d0\u05d9\u05e4\u05d4 \u05dc\u05d4\u05e6\u05d9\u05d2 \u05d0\u05ea \u05d4\u05e1\u05e4\u05d9\u05e8\u05d4')
    KeySubtitle = [regex]::Unescape('\u05d4\u05ea\u05de\u05d5\u05e0\u05d5\u05ea \u05de\u05d5\u05e6\u05e4\u05e0\u05d5\u05ea')
    WrongKey = [regex]::Unescape('\u05d4\u05e7\u05d5\u05d3 \u05e9\u05d2\u05d5\u05d9, \u05e0\u05e1\u05d5 \u05e9\u05d5\u05d1.')
    KeyWindowTitle = [regex]::Unescape('\u05e7\u05d5\u05d3 \u05d2\u05d9\u05e9\u05d4 - \u05e9\u05e2\u05d5\u05df \u05d4\u05e1\u05e4\u05d9\u05e8\u05d4 \u05dc\u05d0\u05d7\u05d5\u05e8')
    Later = [regex]::Unescape('\u05d0\u05d7\u05e8 \u05db\u05da')
}
$InstallTitle = $Label.InstallTitle
$UninstallTitle = $Label.UninstallTitle
$failures = 0
New-Item -ItemType Directory -Force -Path $ScreenshotDir | Out-Null

function Test-That([string]$Description, [scriptblock]$Condition) {
    $passed = try { [bool](& $Condition) } catch { $false }
    if ($passed) { Write-Host "  ok     $Description" }
    else { Write-Host "  FAILED $Description"; $script:failures++ }
}

function Get-Log([string]$Path) {
    if (Test-Path $Path) { Get-Content $Path -Raw -Encoding UTF8 } else { '' }
}

function Show-Log([string]$Path) {
    (Get-Log $Path) -split "`r?`n" | Where-Object { $_ } | ForEach-Object { Write-Host "    | $_" }
}

function New-Package([int]$DaysAhead, [switch]$Encrypted) {
    # A ZIP like GitHub's of this checkout, with a target date $DaysAhead from today. Its
    # repository does not exist, so the installed app gets a stand-in for Remote.psm1 that
    # serves the pictures from a folder of its own.
    $staging = Join-Path $env:TEMP "e2e_package_$([guid]::NewGuid())"
    $folder = Join-Path $staging 'AutoCustomBackgroundDesktop-e2e'
    New-Item -ItemType Directory -Force -Path $folder | Out-Null
    Copy-Item "$RepoRoot\Src", "$RepoRoot\backgrounds" -Destination $folder -Recurse
    $config = Get-Content "$folder\Src\config.json" -Raw -Encoding UTF8 | ConvertFrom-Json
    $config.github.username = 'e2e-no-such-user-0'
    $config.wallpaper.targetDate = (Get-Date).AddDays($DaysAhead).ToString('yyyy-MM-dd')
    # Fixed values, so the test does not depend on the repository's own choices.
    $config.github.imagePath = 'backgrounds/1.jpg'
    $config.wallpaper.targets.desktop = $true
    $config.wallpaper.targets.lockScreen = $false
    $config.wallpaper | Add-Member -NotePropertyName liveClock -NotePropertyValue $true -Force
    if ($Encrypted) {
        # The picture is encrypted, as docs/index.html does, and the config names that file.
        $picture = [IO.File]::ReadAllBytes("$folder\backgrounds\1.jpg")
        [IO.File]::WriteAllBytes("$folder\backgrounds\e2e.jpg.enc", (Protect-WpeBytes $picture $AccessKey))
        $config.github.imagePath = 'backgrounds/e2e.jpg.enc'
    }
    $config | ConvertTo-Json -Depth 5 | Set-Content "$folder\Src\config.json" -Encoding UTF8
    Copy-Item "$folder\backgrounds" -Destination "$folder\Src\e2e_remote\backgrounds" -Recurse
    Set-Content "$folder\Src\Modules\Remote.psm1" -Encoding UTF8 -Value @'
function Get-RawUrl($Config, [string]$File) { $File }
function Get-RemoteBytes([string]$Url, [long]$MaxBytes) {
    $path = Join-Path "$PSScriptRoot\..\e2e_remote" $Url
    if (-not (Test-Path -LiteralPath $path)) { throw "404: $Url" }
    return , [IO.File]::ReadAllBytes($path)
}
Export-ModuleMember -Function Get-RawUrl, Get-RemoteBytes
'@

    $zip = "$staging.zip"
    [IO.Compression.ZipFile]::CreateFromDirectory($folder, $zip, 'Optimal', $true)
    Remove-Item $staging -Recurse -Force
    return $zip
}

function Start-Exe([string]$Name, [string]$Arguments) {
    # Starts it without administrator rights: this test runs as an administrator, and
    # runas' "Basic User" level keeps the Administrators group for "deny only", as Windows
    # does for a program started from the desktop. runas does not quote, so the arguments
    # must have no spaces.
    $exe = Join-Path $ExeDir "$Name.exe"
    $running = @(Get-Process -Name $Name -ErrorAction SilentlyContinue).Id
    runas /trustlevel:0x20000 "$exe $Arguments" | Out-Null
    $deadline = (Get-Date).AddSeconds(30)
    do {
        $process = Get-Process -Name $Name -ErrorAction SilentlyContinue | Where-Object Id -NotIn $running | Select-Object -First 1
        if ($process) {
            $null = $process.Handle   # keeps the exit code readable once it ends
            return $process
        }
        Start-Sleep -Milliseconds 200
    } while ((Get-Date) -lt $deadline)
    throw "$Name.exe did not start."
}

function Wait-Exit($Process, [int]$Seconds = 600) {
    # Returns the exit code, or $null if it was still running.
    if (-not $Process.WaitForExit($Seconds * 1000)) {
        Stop-Process -Id $Process.Id -Force -ErrorAction SilentlyContinue
        return $null
    }
    return $Process.ExitCode
}

# --- Driving a window -----------------------------------------------------------------

function Find-Window([string]$Title, $Process) {
    $condition = [Windows.Automation.AndCondition]::new(
        [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty, $Title),
        [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ProcessIdProperty, $Process.Id))
    $deadline = (Get-Date).AddSeconds(60)
    do {
        $window = [Windows.Automation.AutomationElement]::RootElement.FindFirst('Children', $condition)
        if ($window) { return $window }
        Start-Sleep -Milliseconds 500
    } while ((Get-Date) -lt $deadline)
    throw "The window '$Title' did not open."
}

function Wait-Control($Window, [string]$Name, [int]$Seconds = 120) {
    # A visible, enabled control with this text.
    $condition = [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty, $Name)
    $deadline = (Get-Date).AddSeconds($Seconds)
    do {
        foreach ($control in $Window.FindAll('Descendants', $condition)) {
            if (-not $control.Current.IsOffscreen -and $control.Current.IsEnabled) { return $control }
        }
        Start-Sleep -Milliseconds 500
    } while ((Get-Date) -lt $deadline)
    throw "'$Name' did not appear."
}

function Invoke-Control($Window, [string]$Name, [int]$Seconds = 120) {
    # Clicks it with the mouse, as a user would.
    $area = (Wait-Control $Window $Name $Seconds).Current.BoundingRectangle
    [E2EMouse]::SetForegroundWindow([IntPtr]$Window.Current.NativeWindowHandle) | Out-Null
    Start-Sleep -Milliseconds 300
    [E2EMouse]::Click([int]($area.X + $area.Width / 2), [int]($area.Y + $area.Height / 2))
}

function Enter-Text($Window, [string]$Text) {
    # Types into the window's text box: clicks it, clears it and types.
    $condition = [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ControlTypeProperty, [Windows.Automation.ControlType]::Edit)
    $deadline = (Get-Date).AddSeconds(30)
    do {
        $edit = $Window.FindFirst('Descendants', $condition)
        if (-not $edit) { Start-Sleep -Milliseconds 300 }
    } while (-not $edit -and (Get-Date) -lt $deadline)
    if (-not $edit) { throw 'The text box did not appear.' }
    $area = $edit.Current.BoundingRectangle
    [E2EMouse]::SetForegroundWindow([IntPtr]$Window.Current.NativeWindowHandle) | Out-Null
    Start-Sleep -Milliseconds 300
    [E2EMouse]::Click([int]($area.X + $area.Width / 2), [int]($area.Y + $area.Height / 2))
    Start-Sleep -Milliseconds 300
    [Windows.Forms.SendKeys]::SendWait('{END}+{HOME}{DEL}')
    [Windows.Forms.SendKeys]::SendWait($Text)
}

function Save-Screenshot($Window, [string]$Name) {
    Start-Sleep -Milliseconds 800
    $area = $Window.Current.BoundingRectangle
    $bitmap = [Drawing.Bitmap]::new([int]$area.Width, [int]$area.Height)
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    try {
        $graphics.CopyFromScreen([int]$area.X, [int]$area.Y, 0, 0, $bitmap.Size)
        $bitmap.Save((Join-Path $ScreenshotDir "$Name.png"))
    }
    finally { $graphics.Dispose(); $bitmap.Dispose() }
}

function Save-Desktop([string]$Name) {
    # The whole screen, with all windows minimized as "Show desktop" does.
    $shell = New-Object -ComObject Shell.Application
    $shell.ToggleDesktop()
    Start-Sleep -Seconds 3
    $area = [Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bitmap = [Drawing.Bitmap]::new($area.Width, $area.Height)
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    try {
        $graphics.CopyFromScreen($area.X, $area.Y, 0, 0, $bitmap.Size)
        $bitmap.Save((Join-Path $ScreenshotDir "$Name.png"))
    }
    finally { $graphics.Dispose(); $bitmap.Dispose() }
    $shell.ToggleDesktop()
    Start-Sleep -Seconds 1
}

function Wait-LiveClock([bool]$Running) {
    # True once the live clock's process runs and showed its window, or once it ended.
    $deadline = (Get-Date).AddSeconds(40)
    do {
        $processes = @(Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" | Where-Object { $_.CommandLine -match 'live_clock\.ps1' })
        if (-not $Running -and -not $processes.Count) { return $true }
        if ($Running -and $processes.Count -eq 1 -and (Get-Log "$AppDir\logs\live_clock.log") -match 'Shown at') { return $true }
        Start-Sleep -Seconds 1
    } while ((Get-Date) -lt $deadline)
    Show-Log "$AppDir\logs\live_clock.log"
    return $false
}

# --- Checks ---------------------------------------------------------------------------

function Test-Installed([bool]$LockScreen) {
    Test-That 'only the Src folder was installed' { -not (Get-ChildItem $AppDir -Directory | ForEach-Object Name | Where-Object { $_ -notin 'Src', 'cache', 'logs' }) }
    Test-That 'the picture is kept in TEMP, not in the app folder' { (Test-Path "$env:TEMP\wallpaper_countdown_images\wallpaper.png") -and -not (Test-Path "$AppDir\backgrounds") }
    $logs = Get-ChildItem "$AppDir\logs" -Filter *.log -ErrorAction SilentlyContinue | Get-Content -Raw -Encoding UTF8
    Test-That 'install.ps1 logged success' { (Get-Log $InstallLog) -match 'Installed\.' }
    Test-That 'the task runs daily and at logon' { (Get-ScheduledTask -TaskName $TaskName).Triggers.Count -eq 2 }
    Test-That 'the first run set the desktop wallpaper' { $logs -match 'Desktop wallpaper set' }
    Test-That 'Windows uses it as the desktop wallpaper' { (Get-ItemProperty 'HKCU:\Control Panel\Desktop').Wallpaper -like '*\wallpaper_countdown_images\desktop-*.png' }
    Test-That 'the live clock is on the desktop' { Wait-LiveClock $true }
    Test-That "the lock screen choice was saved ($LockScreen)" { (Get-Content "$AppDir\settings.json" -Raw | ConvertFrom-Json).targets.lockScreen -eq $LockScreen }
    Test-That "the lock screen was set only if chosen ($LockScreen)" { (Test-Path "$AppDir\cache\lockscreen-applied.flag") -eq $LockScreen }
}

function Test-NothingLeft {
    Test-That 'the app folder is gone' { -not (Test-Path $AppDir) }
    Test-That 'the live clock ended' { Wait-LiveClock $false }
    Test-That 'no staging folder is left' { -not (Test-Path "$AppDir.new") }
    Test-That 'no pictures are left in TEMP' { -not (Test-Path "$env:TEMP\wallpaper_countdown_images") }
    Test-That 'the scheduled task is gone' { -not (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) }
    Test-That 'no folder in %LOCALAPPDATA%' { -not (Test-Path "$env:LOCALAPPDATA\WallpaperCountdown") }
    Test-That 'no downloaded ZIP is left in TEMP' { -not (Get-ChildItem (Split-Path $InstallLog), $env:TEMP -Filter 'wallpaper_countdown_*.zip' -ErrorAction SilentlyContinue) }
    Test-That 'no uninstaller copy is left in TEMP' { -not (Test-Path "$env:TEMP\wallpaper_countdown_uninstall") }
    Test-That 'the desktop wallpaper is cleared' { (Get-ItemProperty 'HKCU:\Control Panel\Desktop').Wallpaper -eq '' }
}

function Reset-Machine {
    # Also what a failed scenario left, so the next one starts clean.
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    Remove-Item $AppDir, "$AppDir.new", "$env:TEMP\wallpaper_countdown_images", $InstallLog, $UninstallLog, "$env:TEMP\wallpaper_countdown_uninstall" -Recurse -Force -ErrorAction SilentlyContinue
    Get-ChildItem (Split-Path $InstallLog), $env:TEMP -Filter 'wallpaper_countdown_*.zip' -ErrorAction SilentlyContinue | Remove-Item -Force
}

function Close-Window($Window, [string]$Name, [string]$Problem) {
    # After a scenario went wrong: keeps a screenshot of the window, then closes it with
    # its own button, so the program can clean up after itself.
    Write-Host "  $Problem"
    if (-not $Window) { return }
    try {
        Save-Screenshot $Window "$Name-failed"
        Invoke-Control $Window $Label.Close 10
    }
    catch { Write-Host "  Could not close the window: $_" }
}

Write-Host "Windows user: $env:USERDOMAIN\$env:USERNAME ($Sid)"
Write-Host "explorer.exe sessions: $((Get-Process explorer -ErrorAction SilentlyContinue).SessionId -join ', ')"
Write-Host "This process' session: $((Get-Process -Id $PID).SessionId)"
$groups = Join-Path $env:TEMP 'e2e_groups.csv'
runas /trustlevel:0x20000 "cmd.exe /c whoami /groups /fo csv > $groups" | Out-Null
$deadline = (Get-Date).AddSeconds(15)
while (-not ((Test-Path $groups) -and (Get-Item $groups).Length) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 300 }
Start-Sleep -Milliseconds 500
$administrators = Import-Csv $groups -ErrorAction SilentlyContinue | Where-Object 'Group Name' -EQ 'BUILTIN\Administrators'
Write-Host "The EXE files run with BUILTIN\Administrators: $($administrators.Attributes)"
Test-That 'the EXE files run without administrator rights' { $administrators.Attributes -match 'deny only' }

# ---------------------------------------------------------------------------------------
Write-Host "`n== 1. The install wizard, with the lock screen chosen too"
Reset-Machine
$package = New-Package 5
$process = Start-Exe install "-Source $package"
$window = $null
try {
    $window = Find-Window $InstallTitle $process
    Wait-Control $window $Label.Next | Out-Null
    Save-Screenshot $window '1-install-welcome'
    Invoke-Control $window $Label.Next
    Invoke-Control $window $Label.LockScreen
    Wait-Control $window $Label.Install | Out-Null
    Save-Screenshot $window '2-install-settings'
    Invoke-Control $window $Label.Install
    Start-Sleep -Seconds 1
    Save-Screenshot $window '3-install-progress'
    Wait-Control $window $Label.Finish 600 | Out-Null
    Save-Screenshot $window '4-install-done'
    Invoke-Control $window $Label.Finish
}
catch { Close-Window $window '1-install' $_ }
$exitCode = Wait-Exit $process 60
Show-Log $InstallLog
Test-That 'install.exe exited with 0' { $exitCode -eq 0 }
Test-Installed $true

# ---------------------------------------------------------------------------------------
Write-Host "`n== 2. The uninstall window"
$process = Start-Exe uninstall
$window = $null
try {
    $window = Find-Window $UninstallTitle $process
    Wait-Control $window $Label.Uninstall | Out-Null
    Save-Screenshot $window '5-uninstall-confirm'
    Invoke-Control $window $Label.Uninstall
    Wait-Control $window $Label.Close 300 | Out-Null
    Save-Screenshot $window '6-uninstall-done'
    Invoke-Control $window $Label.Close
}
catch { Close-Window $window '2-uninstall' $_ }
$exitCode = Wait-Exit $process 60
Show-Log $UninstallLog
Test-That 'uninstall.exe exited with 0' { $exitCode -eq 0 }
Test-That 'every step succeeded, the lock screen included' { (Get-Log $UninstallLog) -match 'Uninstalled\.' -and (Get-Log $UninstallLog) -notmatch 'Failed:' }
Test-NothingLeft

# ---------------------------------------------------------------------------------------
Write-Host "`n== 3. A silent install, then the app removes itself when the countdown is over"
Reset-Machine
$exitCode = Wait-Exit (Start-Exe install "-Silent -Source $package")
Show-Log $InstallLog
Test-That 'install.exe -Silent exited with 0' { $exitCode -eq 0 }
Test-Installed $false

try {
    $config = Get-Content "$AppDir\Src\config.json" -Raw -Encoding UTF8 | ConvertFrom-Json
    $config.wallpaper.targetDate = (Get-Date).AddDays(-1).ToString('yyyy-MM-dd')
    $config | ConvertTo-Json -Depth 5 | Set-Content "$AppDir\Src\config.json" -Encoding UTF8
    Start-ScheduledTask -TaskName $TaskName
}
catch { Write-Host "  $_" }
$deadline = (Get-Date).AddSeconds(120)
while ((Get-Log $UninstallLog) -notmatch 'Uninstalled\.|Could not' -and (Get-Date) -lt $deadline) { Start-Sleep -Seconds 1 }
Start-Sleep -Seconds 3
Show-Log $UninstallLog
Test-That 'the daily run uninstalled the app' { (Get-Log $UninstallLog) -match 'Uninstalled\.' }
Test-NothingLeft

# ---------------------------------------------------------------------------------------
Write-Host "`n== 4. The install wizard when the countdown is over"
Reset-Machine
$process = Start-Exe install "-Source $(New-Package -1)"
$window = $null
try {
    $window = Find-Window $InstallTitle $process
    Wait-Control $window $Label.Close | Out-Null
    Save-Screenshot $window '7-install-ended'
    Invoke-Control $window $Label.Close
}
catch { Close-Window $window '4-install-ended' $_ }
$exitCode = Wait-Exit $process 60
Test-That 'install.exe exited with 1 and installed nothing' { $exitCode -eq 1 -and -not (Test-Path $AppDir) }

# ---------------------------------------------------------------------------------------
Write-Host "`n== 5. A silent install of $Repository@$Branch from GitHub"
$repoConfig = Get-Content "$RepoRoot\Src\config.json" -Raw -Encoding UTF8 | ConvertFrom-Json
if ($repoConfig.github.imagePath -match '\.enc$') {
    # A silent install cannot type the access key.
    Write-Host '  Skipped: the image is encrypted and needs an access key.'
}
else {
    Reset-Machine
    $exitCode = Wait-Exit (Start-Exe install "-Silent -Source https://github.com/$Repository/archive/refs/heads/$Branch.zip")
    Show-Log $InstallLog
    # The repository's own config.json decides: a target date that has passed is refused.
    if ((Get-Log $InstallLog) -match 'has passed') {
        Write-Host '  The target date has passed: nothing was installed.'
        Test-That 'install.exe -Silent exited with 1' { $exitCode -eq 1 }
    }
    else {
        Test-That 'install.exe -Silent exited with 0' { $exitCode -eq 0 }
        Test-That 'install.ps1 logged success' { (Get-Log $InstallLog) -match 'Installed\.' }
        if ($repoConfig.wallpaper.liveClock) { Test-That 'the live clock is on the desktop' { Wait-LiveClock $true } }
        try { Save-Desktop '9-desktop' } catch { Write-Host "  No picture of the desktop: $_" }
        Test-That 'uninstall.exe -Silent exited with 0' { (Wait-Exit (Start-Exe uninstall '-Silent')) -eq 0 }
    }
    Test-NothingLeft
}

# ---------------------------------------------------------------------------------------
Write-Host "`n== 6. uninstall.exe when nothing is installed"
Reset-Machine
$process = Start-Exe uninstall
$window = $null
try {
    $window = Find-Window $UninstallTitle $process
    Wait-Control $window $Label.Close | Out-Null
    Save-Screenshot $window '8-uninstall-not-installed'
    Invoke-Control $window $Label.Close
}
catch { Close-Window $window '6-uninstall-not-installed' $_ }
Test-That 'uninstall.exe exited with 0' { (Wait-Exit $process 60) -eq 0 }
Test-That 'it logged that the app is not installed' { (Get-Log $UninstallLog) -match 'Not installed' }

# ---------------------------------------------------------------------------------------
Write-Host "`n== 8. The install wizard asks for the access key when the image is encrypted"
Reset-Machine
$process = Start-Exe install "-Source $(New-Package 5 -Encrypted)"
$window = $null
try {
    $window = Find-Window $InstallTitle $process
    Wait-Control $window $Label.Next | Out-Null
    Invoke-Control $window $Label.Next
    Wait-Control $window $Label.SettingsSubtitle | Out-Null
    Invoke-Control $window $Label.Next
    Wait-Control $window $Label.KeySubtitle | Out-Null
    Enter-Text $window 'a wrong key'
    Invoke-Control $window $Label.Install
    Wait-Control $window $Label.WrongKey 60 | Out-Null
    Save-Screenshot $window '10-key-wrong'
    Enter-Text $window $AccessKey
    Save-Screenshot $window '11-key-typed'
    Invoke-Control $window $Label.Install
    Wait-Control $window $Label.Finish 600 | Out-Null
    Save-Screenshot $window '12-key-done'
    Invoke-Control $window $Label.Finish
}
catch { Close-Window $window '8-install-key' $_ }
$exitCode = Wait-Exit $process 60
Show-Log $InstallLog
Test-That 'install.exe exited with 0' { $exitCode -eq 0 }
Test-Installed $false
Test-That 'the key was stored for this user' { Test-Path "$AppDir\key.dat" }
Test-That 'the first update used it without asking' { -not ((Get-ChildItem "$AppDir\logs" -Filter *.log | Get-Content -Raw -Encoding UTF8) -match 'Saved the new image key') }
Remove-Item "$AppDir\key.dat" -Force -ErrorAction SilentlyContinue
$exitCode = Wait-Exit (Start-Exe uninstall '-Silent')
Test-That 'uninstall.exe -Silent exited with 0' { $exitCode -eq 0 }
Test-NothingLeft

# ---------------------------------------------------------------------------------------
Write-Host "`n== 7. The key window is visible when the daily run is started hidden"
# The scheduled task starts daily_run.ps1 through run_hidden.vbs, with a hidden window. The
# key window is shown from that process, and must not be hidden with it.
$probeDir = Join-Path $env:TEMP "e2e_probe_$([guid]::NewGuid())"
New-Item -ItemType Directory -Force -Path $probeDir | Out-Null
New-Item -ItemType Directory -Force -Path "$probeDir\Modules" | Out-Null
Copy-Item "$RepoRoot\Src\run_hidden.vbs", "$RepoRoot\Src\SetupWindow.ps1" -Destination $probeDir
Copy-Item "$RepoRoot\Src\Modules\KeyPrompt.psm1" -Destination "$probeDir\Modules"
Copy-Item "$RepoRoot\Src\icons" -Destination $probeDir -Recurse
Set-Content "$probeDir\daily_run.ps1" -Encoding UTF8 -Value @'
Import-Module "$PSScriptRoot\Modules\KeyPrompt.psm1"
$key = Read-KeyFromUser
Set-Content "$PSScriptRoot\result.txt" "asked, typed [$key]"
'@
$probe = Start-Process wscript.exe -ArgumentList "`"$probeDir\run_hidden.vbs`"" -PassThru
$window = $null
try {
    $condition = [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty, $Label.KeyWindowTitle)
    $deadline = (Get-Date).AddSeconds(40)
    do {
        $window = [Windows.Automation.AutomationElement]::RootElement.FindFirst('Children', $condition)
        if (-not $window) { Start-Sleep -Milliseconds 500 }
    } while (-not $window -and (Get-Date) -lt $deadline)
    Test-That 'the key window opened and is visible' { $window -and -not $window.Current.IsOffscreen }
    if ($window) {
        Save-Screenshot $window '9-key-prompt'
        Invoke-Control $window $Label.Later 10
    }
}
catch { Write-Host "  $_" }
$closed = $probe.WaitForExit(20000)
Test-That 'the window closed with its button and the run went on' { $closed -and (Test-Path "$probeDir\result.txt") }
# What is left if the window never appeared: the hidden PowerShell that waits for it.
Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" | Where-Object { $_.CommandLine -like "*$probeDir*" } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Stop-Process -Id $probe.Id -Force -ErrorAction SilentlyContinue
Remove-Item $probeDir -Recurse -Force -ErrorAction SilentlyContinue

Write-Host ''
if ($failures) { Write-Host "$failures check(s) failed."; exit 1 }
Write-Host 'All checks passed.'
