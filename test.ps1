# CI only: breaks Windows settings on purpose, then runs tweak.ps1 the way a user does (irm | iex).
if (-not $env:CI) { throw 'Only for throwaway CI machines.' }
$ErrorActionPreference = 'Stop'

$bytes = [IO.File]::ReadAllBytes("$PSScriptRoot\tweak.ps1")
if ($bytes[0] -eq 0xEF) { throw 'tweak.ps1 has a BOM, which breaks irm | iex' }

$global:Answer = ''
$global:Restarts = 0
function Read-Host($Prompt) {
    $reply = if ($Prompt -match 'Monitore') { 'J' } else { $global:Answer }
    Write-Host "$Prompt : '$reply'"
    $reply
}
function Restart-Computer([switch]$Force) { $global:Restarts++ }
function Checkpoint-Computer { }

function Assert($Condition, [string]$Message) {
    if (-not $Condition) { throw "FAILED: $Message" }
    Write-Host "ok: $Message"
}

$cv = 'Software\Microsoft\Windows\CurrentVersion'
$user = 'HKEY_CURRENT_USER'
$machine = 'HKEY_LOCAL_MACHINE'
$control = "$machine\SYSTEM\CurrentControlSet\Control"
$values = [ordered]@{
    GameMode     = "$user\Software\Microsoft\GameBar", 'AutoGameModeEnabled'
    Capture      = "$user\$cv\GameDVR", 'HistoricalCaptureEnabled'
    Windowed     = "$user\Software\Microsoft\DirectX\UserGpuPreferences", 'DirectXUserGlobalSettings'
    Steam        = "$user\$cv\Explorer\StartupApproved\Run", 'Steam'
    Spotify      = "$user\$cv\Explorer\StartupApproved\Run", 'Spotify'
    Discord      = "$user\$cv\Explorer\StartupApproved\Run", 'Discord'
    ITunes       = "$machine\$cv\Explorer\StartupApproved\Run32", 'iTunesHelper'
    Delivery     = "HKEY_USERS\S-1-5-20\$cv\DeliveryOptimization\Settings", 'DownloadMode'
    Transparency = "$user\$cv\Themes\Personalize", 'EnableTransparency'
    Trim         = "$control\FileSystem", 'DisableDeleteNotification'
    PageFile     = "$control\Session Manager\Memory Management", 'PagingFiles'
    Hags         = "$control\GraphicsDrivers", 'HwSchMode'
}

function Read-State {
    $state = [ordered]@{}
    foreach ($id in $values.Keys) {
        $value = [Microsoft.Win32.Registry]::GetValue($values[$id][0], $values[$id][1], $null)
        $state[$id] = if ($null -eq $value) { '<absent>' } else { @($value) -join ',' }
    }
    $state.Plan = [regex]::Match((powercfg /getactivescheme | Out-String), '[0-9a-f-]{36}').Value
    $state.Hpet = [string](@(bcdedit /enum '{current}') -match '^useplatformclock')
    if ('PcTweakNative' -as [type]) { $state.PowerMode = [string][PcTweakNative]::GetPowerMode() }
    $state
}

function Set-Value([string]$Id, $Value, [string]$Kind) {
    [Microsoft.Win32.Registry]::SetValue($values[$Id][0], $values[$Id][1], $Value, $Kind)
}

Set-Value GameMode 0 DWord
Set-Value Capture 1 DWord
Set-Value Windowed 'VRROptimizeEnable=1;' String
Set-Value Steam ([byte[]](2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)) Binary
Set-Value Spotify ([byte[]](3, 0, 0, 0, 9, 9, 9, 9, 9, 9, 9, 9)) Binary
Set-Value Trim 1 DWord
Set-Value PageFile ([string[]]@()) MultiString
foreach ($app in 'Steam', 'Spotify', 'Discord') { [Microsoft.Win32.Registry]::SetValue("$user\$cv\Run", $app, 'x.exe') }
[Microsoft.Win32.Registry]::SetValue("$machine\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run", 'iTunesHelper', 'x.exe')
powercfg /setactive a1841308-3541-4fab-bc81-f71556f20b4a
bcdedit /set '{current}' useplatformclock true

$backup = "$env:ProgramFiles\pc-tweak\backup.json"
$before = Read-State
$before | Out-String | Write-Host
Assert ($before.Plan -eq 'a1841308-3541-4fab-bc81-f71556f20b4a') 'setup: power saver active'
Assert ($before.Hpet) 'setup: HPET forced'
# Windows Server lacks the BitLocker namespace; the script must then leave boot settings alone.
$bitLockerReadable = [bool](Get-CimInstance Win32_EncryptableVolume -Namespace root/cimv2/Security/MicrosoftVolumeEncryption -ErrorAction SilentlyContinue)
Write-Host "BitLocker state readable: $bitLockerReadable"

Write-Host '--- first run'
Invoke-RestMethod $env:TWEAK_URL | Invoke-Expression
$after = Read-State
$after | Out-String | Write-Host
[PcTweakNative]::GetDisplays() | Format-Table | Out-String | Write-Host
Assert ($after.GameMode -eq '1') 'game mode on'
Assert ($after.Capture -eq '0') 'background recording off'
if ([Environment]::OSVersion.Version.Build -ge 22621) {
    Assert ($after.Windowed -eq 'VRROptimizeEnable=1;SwapEffectUpgradeEnable=1;') 'windowed optimization added, other setting kept'
}
Assert ($after.Steam -like '3,*') 'Steam autostart off'
Assert ($after.ITunes -like '3,*') '32-bit autostart off'
Assert ($after.Spotify -eq $before.Spotify) 'already disabled autostart untouched'
Assert ($after.Discord -eq '<absent>') 'Discord autostart untouched'
Assert ($after.Delivery -eq '0') 'update upload off'
Assert ($after.Trim -eq '0') 'TRIM repaired'
Assert ($after.PageFile -eq '?:\pagefile.sys') 'page file repaired'
Assert ($after.Plan -eq '381b4222-f694-41f0-9685-ff5bb260df2e') 'power saver replaced by balanced'
Assert ($after.PowerMode -eq 'ded574b5-45a0-4f42-8737-46345c09c238') 'best performance power mode'
if ($bitLockerReadable) { Assert (-not $after.Hpet) 'forced HPET removed' }
else { Assert ($after.Hpet -eq $before.Hpet) 'forced HPET untouched without BitLocker state' }
Assert ($global:Restarts -eq 1) 'restart requested once'

Write-Host '--- second run'
$hash = (Get-FileHash $backup).Hash
$saved = (Get-Content $backup -Raw -Encoding UTF8 | ConvertFrom-Json).Entries
Invoke-RestMethod $env:TWEAK_URL | Invoke-Expression
Assert ($global:Restarts -eq 1) 'second run changes nothing'
Assert ((Get-FileHash $backup).Hash -eq $hash) 'backup untouched'

Write-Host '--- undo'
$global:Answer = 'Z'
Invoke-RestMethod $env:TWEAK_URL | Invoke-Expression
$undone = Read-State
foreach ($id in $before.Keys) { Assert ($undone[$id] -eq $before[$id]) "restored: $id" }
$savedMode = ($saved | Where-Object Type -eq 'PowerMode').Data
Assert ($undone.PowerMode -eq $savedMode) 'restored: PowerMode'
Assert (-not (Test-Path $backup)) 'backup removed'
Assert ($global:Restarts -eq 2) 'restart requested after undo'
