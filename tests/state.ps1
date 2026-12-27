# Shared by run.ps1 and vm/harness.ps1: breaks Windows settings on purpose and reads them back.
$ErrorActionPreference = 'Stop'

Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class TestDisplay {
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern int ChangeDisplaySettingsExW(string device, IntPtr mode, IntPtr window, uint flags, IntPtr param);
    // Falls back to the saved modes, like a reboot does.
    public static int Reset() { return ChangeDisplaySettingsExW(null, IntPtr.Zero, IntPtr.Zero, 0, IntPtr.Zero); }
}
'@

$cv = 'Software\Microsoft\Windows\CurrentVersion'
$user = 'HKEY_CURRENT_USER'
$machine = 'HKEY_LOCAL_MACHINE'
$control = "$machine\SYSTEM\CurrentControlSet\Control"
$fakeStoreApp = "$user\Software\Classes\Local Settings\$cv\AppModel\SystemAppData\SpotifyAB.SpotifyMusic_test\Spotify"
$game = "$env:SystemRoot\System32\notepad.exe"
$fortnite = "$env:LOCALAPPDATA\FortniteGame\Saved\Config\WindowsClient\GameUserSettings.ini"
$values = [ordered]@{
    GameMode     = "$user\Software\Microsoft\GameBar", 'AutoGameModeEnabled'
    Capture      = "$user\$cv\GameDVR", 'HistoricalCaptureEnabled'
    Windowed     = "$user\Software\Microsoft\DirectX\UserGpuPreferences", 'DirectXUserGlobalSettings'
    GameGpu      = "$user\Software\Microsoft\DirectX\UserGpuPreferences", $game
    Steam        = "$user\$cv\Explorer\StartupApproved\Run", 'Steam'
    Spotify      = "$user\$cv\Explorer\StartupApproved\Run", 'Spotify'
    Discord      = "$user\$cv\Explorer\StartupApproved\Run", 'Discord'
    ITunes       = "$machine\$cv\Explorer\StartupApproved\Run32", 'iTunesHelper'
    StoreApp     = $fakeStoreApp, 'State'
    Delivery     = "HKEY_USERS\S-1-5-20\$cv\DeliveryOptimization\Settings", 'DownloadMode'
    Transparency = "$user\$cv\Themes\Personalize", 'EnableTransparency'
    Trim         = "$control\FileSystem", 'DisableDeleteNotification'
    PageFile     = "$control\Session Manager\Memory Management", 'PagingFiles'
    Hags         = "$control\GraphicsDrivers", 'HwSchMode'
}

function Assert($Condition, [string]$Message) {
    if (-not $Condition) { throw "FAILED: $Message" }
    Write-Host "ok: $Message"
}

function Import-Native([string]$Source) {
    $code = [regex]::Match($Source, "(?s)NativeCode = @'\r?\n(.*?)\r?\n'@").Groups[1].Value
    Add-Type -TypeDefinition $code -IgnoreWarnings
}

function Show-Displays { [PcTweakNative]::GetDisplays() | Format-Table Device, Monitor, Width, Height, Hz, MaxHz | Out-String | Write-Host }
function Get-FastDisplay { [PcTweakNative]::GetDisplays() | Where-Object MaxHz -eq 240 | Select-Object -First 1 }

function Read-State {
    $state = [ordered]@{}
    foreach ($id in $values.Keys) {
        $value = [Microsoft.Win32.Registry]::GetValue($values[$id][0], $values[$id][1], $null)
        $state[$id] = if ($null -eq $value) { '<absent>' } else { @($value) -join ',' }
    }
    $state.Plan = [regex]::Match((powercfg /getactivescheme | Out-String), '[0-9a-f-]{36}').Value
    $state.Hpet = [string](@(bcdedit /enum '{current}') -match '^useplatformclock')
    $state.PowerMode = [string][PcTweakNative]::GetPowerMode()
    $state.Hz = [string](Get-FastDisplay).Hz
    $state.Fortnite = (Get-FileHash $fortnite).Hash
    $state
}

function Set-Value([string]$Id, $Value, [string]$Kind) {
    [Microsoft.Win32.Registry]::SetValue($values[$Id][0], $values[$Id][1], $Value, $Kind)
}

function Set-BadState([string]$AutostartCommand = 'x.exe {0}') {
    Set-Value GameMode 0 DWord
    Set-Value Capture 1 DWord
    Set-Value Windowed 'VRROptimizeEnable=1;' String
    Set-Value Steam ([byte[]](2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)) Binary
    Set-Value Spotify ([byte[]](3, 0, 0, 0, 9, 9, 9, 9, 9, 9, 9, 9)) Binary
    Set-Value StoreApp 2 DWord
    Set-Value Trim 1 DWord
    Set-Value PageFile ([string[]]@()) MultiString
    foreach ($app in 'Steam', 'Spotify', 'Discord') {
        [Microsoft.Win32.Registry]::SetValue("$user\$cv\Run", $app, ($AutostartCommand -f $app))
    }
    [Microsoft.Win32.Registry]::SetValue("$machine\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run", 'iTunesHelper', ($AutostartCommand -f 'iTunes'))
    Set-Value GameGpu 'AutoHDREnable=1;' String
    [Microsoft.Win32.Registry]::SetValue("$user\System\GameConfigStore\Children\test", 'MatchedExeFullPath', $game)
    [Microsoft.Win32.Registry]::SetValue("$user\System\GameConfigStore\Children\test-removed", 'MatchedExeFullPath', 'C:\removed\game.exe')
    New-Item (Split-Path $fortnite) -ItemType Directory -Force | Out-Null
    # Char 252 is not valid UTF-8 on its own, so the restore check proves that the script keeps foreign bytes.
    $ini = '[Other]', 'bUseVSync=Other', '', '[/Script/FortniteGame.FortGameUserSettings]', 'bMotionBlur=True', "Name=$([char]252)",
        'LatencyTweak2=0', 'bUseVSync=True', 'FrameRateLimit=60.000000', '', '[D3DRHIPreference]', 'PreferredFeatureLevel=sm6', ''
    [IO.File]::WriteAllText($fortnite, ($ini -join "`r`n"), [Text.Encoding]::GetEncoding(28591))
    powercfg /setactive a1841308-3541-4fab-bc81-f71556f20b4a
    bcdedit /set '{current}' useplatformclock true
    $display = Get-FastDisplay
    if ($display) { [void][PcTweakNative]::SetHz($display.Device, $display.Width, $display.Height, 60, $true) }

    $state = Read-State
    Assert ($state.Plan -eq 'a1841308-3541-4fab-bc81-f71556f20b4a') 'setup: power saver active'
    Assert ($state.Hpet) 'setup: HPET forced'
    if ($display) { Assert ($state.Hz -eq '60') 'setup: 240 Hz monitor runs at 60 Hz' }
}

function Assert-Tweaked($Before, $After) {
    Assert ($After.GameMode -eq '1') 'game mode on'
    Assert ($After.Capture -eq '0') 'background recording off'
    if ([Environment]::OSVersion.Version.Build -ge 22621) {
        Assert ($After.Windowed -eq 'VRROptimizeEnable=1;SwapEffectUpgradeEnable=1;') 'windowed optimization added, other setting kept'
    } else { Assert ($After.Windowed -eq $Before.Windowed) 'windowed optimization skipped before Windows 11 22H2' }
    Assert ($After.Steam -like '3,*') 'Steam autostart off'
    Assert ($After.ITunes -like '3,*') '32-bit autostart off'
    Assert ($After.StoreApp -eq '1') 'store app autostart off'
    Assert ($After.Spotify -eq $Before.Spotify) 'already disabled autostart untouched'
    Assert ($After.Discord -eq '<absent>') 'Discord autostart untouched'
    Assert ($After.Delivery -eq '0') 'update upload off'
    Assert ($After.Trim -eq '0') 'TRIM repaired'
    Assert ($After.PageFile -eq '?:\pagefile.sys') 'page file repaired'
    Assert ($After.Plan -eq '381b4222-f694-41f0-9685-ff5bb260df2e') 'power saver replaced by balanced'
    Assert ($After.PowerMode -eq 'ded574b5-45a0-4f42-8737-46345c09c238') 'best performance power mode'
    Assert (-not $After.Hpet) 'forced HPET removed'
    if ($Before.Hz) { Assert ($After.Hz -eq '240') 'monitor raised from 60 to 240 Hz' }
    Assert ($After.GameGpu -eq $Before.GameGpu) 'single GPU: game settings untouched'
    $ini = (Get-Content $fortnite) -join '|'
    Assert ($ini -match 'bMotionBlur=False.*\|bUseVSync=False') 'Fortnite: motion blur and VSync off'
    Assert ($ini -match 'bUseVSync=Other') 'Fortnite: other sections untouched'
    Assert ($ini -match 'LatencyTweak2=0') 'Fortnite: Reflex untouched without an NVIDIA card'
    if ($Before.Hz) { Assert ($ini -match 'FrameRateLimit=240\.000000') 'Fortnite: 60 FPS limit raised to 240' }
}

function Assert-Restored($Before, $After) {
    foreach ($id in $Before.Keys) { Assert ($After[$id] -eq $Before[$id]) "restored: $id" }
}
