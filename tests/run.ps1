# CI only: runs tweak.ps1 the way a user does (irm | iex) on a deliberately broken Windows.
if (-not $env:CI) { throw 'Only for throwaway CI machines.' }
. "$PSScriptRoot\state.ps1"

$bytes = [IO.File]::ReadAllBytes("$PSScriptRoot\..\tweak.ps1")
if ($bytes[0] -eq 0xEF) { throw 'tweak.ps1 has a BOM, which breaks irm | iex' }

$global:Answer = ''
$global:Picture = 'J'
$global:MaxFps = ''
$global:Restarts = 0
$global:Hardware = $null
function Read-Host($Prompt) {
    $reply = if ($Prompt -match 'Monitore') { $global:Picture } elseif ($Prompt -match 'maximale FPS') { $global:MaxFps } else { $global:Answer }
    Write-Host "$Prompt : '$reply'"
    $reply
}
function Restart-Computer([switch]$Force) { $global:Restarts++ }
function Checkpoint-Computer { }
function Get-CimInstance($ClassName, $Namespace, $Filter) {
    if ($global:Hardware -and $global:Hardware.ContainsKey($ClassName)) { return $global:Hardware[$ClassName] }
    CimCmdlets\Get-CimInstance @PSBoundParameters
}

$source = Invoke-RestMethod $env:TWEAK_URL
$backup = "$env:ProgramFiles\pc-tweak\backup.json"
function Invoke-Tweak([string]$Reply = '') {
    $global:Answer = $Reply
    $output = Invoke-Expression $source 6>&1 | Out-String
    Write-Host $output
    if ($output -match '\[!\]|Abgebrochen') { throw "FAILED: the script reported an error" }
    $output
}

Import-Native $source
if ($env:PROCESSOR_ARCHITECTURE -eq 'AMD64') {
    & "$PSScriptRoot\monitor.ps1"
    Assert (Get-FastDisplay) 'setup: virtual 240 Hz monitor present'
    & "$PSScriptRoot\nvapi.ps1"
}
Set-BadState
# Planted link: an admin script must not write through it.
$secret = "$env:TEMP\secret"
New-Item $secret -ItemType Directory -Force | Out-Null
Set-Content "$secret\GameUserSettings.ini" '[/Script/X.XUserSettings]', 'bUseVSync=True'
New-Item "$env:LOCALAPPDATA\Planted\Saved\Config" -ItemType Directory -Force | Out-Null
New-Item "$env:LOCALAPPDATA\Planted\Saved\Config\Windows" -ItemType Junction -Value $secret | Out-Null
$before = Read-State
$before | Out-String | Write-Host

Write-Host '--- first run'
$output = Invoke-Tweak
[void][TestDisplay]::Reset()
$after = Read-State
$after | Out-String | Write-Host
Assert-Tweaked $before $after
Assert ($output -match 'Planted' -and (Get-Content "$secret\GameUserSettings.ini") -contains 'bUseVSync=True') 'link to another folder refused'
Assert ((Get-Content $fortnite) -contains 'PreferredFeatureLevel=sm6') 'Fortnite: graphics stay without a yes'
Assert ($global:Restarts -eq 1) 'restart requested once'

Write-Host '--- second run'
$hash = (Get-FileHash $backup).Hash
[void](Invoke-Tweak)
Assert ($global:Restarts -eq 1) 'second run changes nothing'
Assert ((Get-FileHash $backup).Hash -eq $hash) 'backup untouched'

Write-Host '--- undo'
[void](Invoke-Tweak 'Z')
[void][TestDisplay]::Reset()
Assert-Restored $before (Read-State)
Assert (-not (Test-Path $backup)) 'backup removed'
Assert ($global:Restarts -eq 2) 'restart requested after undo'

if (Get-FastDisplay) {
    Write-Host '--- black screen: nobody confirms the picture'
    $global:Picture = ''
    [void](Invoke-Tweak)
    Assert ((Get-FastDisplay).Hz -eq 240) 'new rate active until reboot'
    [void][TestDisplay]::Reset()
    Assert ((Get-FastDisplay).Hz -eq 60) 'old rate back after reboot'
    $global:Picture = 'J'
    [void](Invoke-Tweak 'Z')
    Assert-Restored $before (Read-State)
}

Write-Host '--- simulated PC: Ryzen 9 9950X3D, RTX 5090, monitor on the mainboard, one slow RAM stick'
$highPerformance = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
powercfg /setactive $highPerformance
$modeBefore = (Read-State).PowerMode
$global:Hardware = @{
    Win32_Processor       = [pscustomobject]@{ Name = 'AMD Ryzen 9 9950X3D 16-Core Processor' }
    Win32_ComputerSystem  = [pscustomobject]@{ TotalPhysicalMemory = 32GB }
    Win32_Battery         = $null
    Win32_PhysicalMemory  = [pscustomobject]@{ ConfiguredClockSpeed = 4800; SMBIOSMemoryType = 34; PartNumber = 'F5-6000J3038F16G  ' }
    Win32_VideoController = @(
        [pscustomobject]@{ Name = 'NVIDIA GeForce RTX 5090'; DriverDate = (Get-Date).AddYears(-2); CurrentHorizontalResolution = $null },
        [pscustomobject]@{ Name = 'AMD Radeon(TM) Graphics'; DriverDate = (Get-Date); CurrentHorizontalResolution = 2560 }
    )
}
# A program that keeps one core busy, outside the Windows folder.
Copy-Item "$PSHOME\powershell.exe" "$env:TEMP\hog.exe"
$hog = Start-Process "$env:TEMP\hog.exe" '-NoProfile -Command while (1) { }' -PassThru -WindowStyle Hidden
# NVIDIA's settings: the user once allowed three frames in the queue.
$driver = "$env:TEMP\nvidia.txt"
if ($env:PROCESSOR_ARCHITECTURE -eq 'AMD64') { Set-Content $driver '7ba09e=3', '1057eb71=1' }
$global:MaxFps = 'J'
$output = Invoke-Tweak
$global:MaxFps = ''
Stop-Process $hog
if ($env:PROCESSOR_ARCHITECTURE -eq 'AMD64') {
    Assert (((Get-Content $driver) -join ' ') -eq '5f543=1 7ba09e=1 1057eb71=1') 'NVIDIA driver: low latency on, other setting kept'
}
$state = Read-State
Assert ($state.Plan -eq '381b4222-f694-41f0-9685-ff5bb260df2e') 'X3D: balanced plan'
Assert ($state.PowerMode -eq $modeBefore) 'X3D: power mode untouched'
Assert ($state.Hags -eq '2') 'RTX 50: hardware GPU scheduling on'
Assert ($state.GameGpu -eq 'AutoHDREnable=1;GpuPreference=2;') 'two GPUs: game uses the fast one, other setting kept'
foreach ($line in 'LatencyTweak2=2', 'PreferredFeatureLevel=es31', 'MeshQuality=0') { Assert ((Get-Content $fortnite) -contains $line) "Fortnite maximum FPS: $line" }
$text = ($gameFiles | ForEach-Object { [IO.File]::ReadAllText($_[0]) }) -join ''
foreach ($line in 'ReflexMode = "1"', 'NVReflex=1', 'NvidiaLowLatency 1') { Assert ($text.Contains($line)) "NVIDIA: $line" }
foreach ($hint in 'Grafiktreiber ist von', 'nvidia.com/drivers', 'ngt am Mainboard', 'RAM kann 6000 MT/s', 'Nur ein RAM-Riegel', 'NVIDIA Reflex', 'AMD-Chipsatztreiber fehlt', 'hog braucht im Hintergrund') {
    Assert ($output -match [regex]::Escape($hint)) "hint: $hint"
}
[void](Invoke-Tweak 'Z')
$state = Read-State
Assert ($state.Plan -eq $highPerformance) 'X3D: high performance plan restored'
foreach ($id in @($before.Keys) -notmatch 'Plan|PowerMode') { Assert ($state[$id] -eq $before[$id]) "X3D: $id restored" }
if ($env:PROCESSOR_ARCHITECTURE -eq 'AMD64') {
    Assert (((Get-Content $driver) -join ' ') -eq '7ba09e=3 1057eb71=1') 'NVIDIA driver: old values restored'
}

Write-Host '--- backup of the first public version'
New-Item (Split-Path $backup) -ItemType Directory -Force | Out-Null
$old = @{ Type = 'Fortnite'; Id = 'bUseVSync'; Data = @{ File = $fortnite; Name = 'bUseVSync'; Value = 'Old' } }
@{ Entries = @($old) } | ConvertTo-Json -Depth 5 | Set-Content $backup -Encoding UTF8
[void](Invoke-Tweak 'Z')
Assert ((Get-Content $fortnite) -contains 'bUseVSync=Old') 'old backup still works'
Set-Content $fortnite ((Get-Content $fortnite) -replace 'bUseVSync=Old', 'bUseVSync=True')

Write-Host '--- simulated PC: healthy laptop, RTX 4070, low RAM'
$global:Hardware = @{
    Win32_Processor       = [pscustomobject]@{ Name = 'Intel(R) Core(TM) i7-14700HX' }
    Win32_ComputerSystem  = [pscustomobject]@{ TotalPhysicalMemory = 8GB }
    Win32_Battery         = [pscustomobject]@{ BatteryStatus = 2 }
    Win32_PhysicalMemory  = @([pscustomobject]@{ ConfiguredClockSpeed = 5600; SMBIOSMemoryType = 34 }, [pscustomobject]@{ ConfiguredClockSpeed = 5600; SMBIOSMemoryType = 34 })
    Win32_VideoController = [pscustomobject]@{ Name = 'NVIDIA GeForce RTX 4070 Laptop GPU'; DriverDate = (Get-Date); CurrentHorizontalResolution = $null }
}
# Unreal writes UTF-16 as soon as a setting contains a special character.
[IO.File]::WriteAllText($fortnite, [IO.File]::ReadAllText($fortnite), [Text.Encoding]::Unicode)
$hash = (Get-FileHash $fortnite).Hash
Remove-Item $driver -ErrorAction SilentlyContinue
$output = Invoke-Tweak
$state = Read-State
Assert ((Get-Content $fortnite) -contains 'LatencyTweak2=1') 'UTF-16: Fortnite settings changed'
if ($env:PROCESSOR_ARCHITECTURE -eq 'AMD64') {
    Assert (((Get-Content $driver) -join ' ') -eq '5f543=1 7ba09e=1') 'NVIDIA driver: low latency on, nothing was set before'
    $output = Invoke-Tweak
    Assert ($output -match 'NVIDIA-Treiber.*schon optimal') 'NVIDIA driver: second run changes nothing'
}
Assert ($state.Plan -eq $highPerformance) 'laptop: own power plan untouched'
Assert ($state.Transparency -eq '0') 'low RAM: transparency off'
Assert ($output -notmatch 'Mainboard|MT/s|RAM-Riegel|Grafiktreiber ist|PCIe|Chipsatz') 'laptop: no wrong hints'
Assert ($output -match 'Sparsam-Grafik') 'laptop: hint for the direct GPU mode'
[void](Invoke-Tweak 'Z')
if ($env:PROCESSOR_ARCHITECTURE -eq 'AMD64') { Assert (-not (Get-Content $driver)) 'NVIDIA driver: back to its defaults' }
Assert ((Get-FileHash $fortnite).Hash -eq $hash) 'UTF-16: Fortnite file restored byte for byte'
Assert (-not (Test-Path $backup)) 'backup removed at the end'
