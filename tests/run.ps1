# CI only: runs tweak.ps1 the way a user does (irm | iex) on a deliberately broken Windows.
if (-not $env:CI) { throw 'Only for throwaway CI machines.' }
. "$PSScriptRoot\state.ps1"

$bytes = [IO.File]::ReadAllBytes("$PSScriptRoot\..\tweak.ps1")
if ($bytes[0] -eq 0xEF) { throw 'tweak.ps1 has a BOM, which breaks irm | iex' }

$global:Answer = ''
$global:Picture = 'J'
$global:Restarts = 0
$global:Hardware = $null
function Read-Host($Prompt) {
    $reply = if ($Prompt -match 'Monitore') { $global:Picture } else { $global:Answer }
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
}
Set-BadState
$before = Read-State
$before | Out-String | Write-Host

Write-Host '--- first run'
[void](Invoke-Tweak)
[void][TestDisplay]::Reset()
$after = Read-State
$after | Out-String | Write-Host
Assert-Tweaked $before $after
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
    Win32_PhysicalMemory  = [pscustomobject]@{ ConfiguredClockSpeed = 4800; SMBIOSMemoryType = 34 }
    Win32_VideoController = @(
        [pscustomobject]@{ Name = 'NVIDIA GeForce RTX 5090'; DriverDate = (Get-Date).AddYears(-2); CurrentHorizontalResolution = $null },
        [pscustomobject]@{ Name = 'AMD Radeon(TM) Graphics'; DriverDate = (Get-Date); CurrentHorizontalResolution = 2560 }
    )
}
$output = Invoke-Tweak
$state = Read-State
Assert ($state.Plan -eq '381b4222-f694-41f0-9685-ff5bb260df2e') 'X3D: balanced plan'
Assert ($state.PowerMode -eq $modeBefore) 'X3D: power mode untouched'
Assert ($state.Hags -eq '2') 'RTX 50: hardware GPU scheduling on'
Assert ($state.GameGpu -eq 'AutoHDREnable=1;GpuPreference=2;') 'two GPUs: game uses the fast one, other setting kept'
Assert ((Get-Content $fortnite) -contains 'LatencyTweak2=1') 'NVIDIA: Fortnite Reflex on'
foreach ($hint in 'Grafiktreiber ist von', 'nvidia.com/drivers', 'ngt am Mainboard', 'uft mit 4800 MT/s', 'Nur ein RAM-Riegel', 'NVIDIA Reflex', 'Fortnite: Rendering-Modus') {
    Assert ($output -match [regex]::Escape($hint)) "hint: $hint"
}
[void](Invoke-Tweak 'Z')
$state = Read-State
Assert ($state.Plan -eq $highPerformance) 'X3D: high performance plan restored'
foreach ($id in 'GameGpu', 'Fortnite') { Assert ($state[$id] -eq $before[$id]) "X3D: $id restored" }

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
$output = Invoke-Tweak
$state = Read-State
Assert ((Get-Content $fortnite) -contains 'LatencyTweak2=1') 'UTF-16: Fortnite settings changed'
Assert ($state.Plan -eq $highPerformance) 'laptop: own power plan untouched'
Assert ($state.Transparency -eq '0') 'low RAM: transparency off'
Assert ($output -notmatch 'Mainboard|uft mit \d+ MT|RAM-Riegel|Grafiktreiber ist') 'laptop: no wrong hints'
[void](Invoke-Tweak 'Z')
Assert ((Get-FileHash $fortnite).Hash -eq $hash) 'UTF-16: Fortnite file restored byte for byte'
Assert (-not (Test-Path $backup)) 'backup removed at the end'
