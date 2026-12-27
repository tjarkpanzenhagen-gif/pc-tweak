# pc-tweak: one command, safe Windows gaming tweaks, full undo.
# Runs through "irm <url> | iex", so this file must stay UTF-8 without BOM.
param([string]$UserSid)

$Url = 'https://raw.githubusercontent.com/tjarkpanzenhagen-gif/pc-tweak/main/tweak.ps1'

$NativeCode = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public static class PcTweakNative {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct DEVMODE {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string DeviceName;
        public ushort SpecVersion, DriverVersion, Size, DriverExtra;
        public uint Fields;
        public int PositionX, PositionY;
        public uint Orientation, FixedOutput;
        public short Color, Duplex, YResolution, TTOption, Collate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string FormName;
        public ushort LogPixels;
        public uint BitsPerPel, Width, Height, DisplayFlags, Frequency;
        public uint ICMMethod, ICMIntent, MediaType, DitherType, Reserved1, Reserved2, PanningWidth, PanningHeight;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct DISPLAY_DEVICE {
        public int Size;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string DeviceName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceString;
        public uint StateFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceID;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceKey;
    }

    public class Display {
        public string Device, Monitor;
        public int Width, Height, Hz, MaxHz;
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern bool EnumDisplayDevicesW(string device, uint index, ref DISPLAY_DEVICE info, uint flags);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern bool EnumDisplaySettingsW(string device, int index, ref DEVMODE mode);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern int ChangeDisplaySettingsExW(string device, ref DEVMODE mode, IntPtr window, uint flags, IntPtr param);
    [DllImport("powrprof.dll")]
    static extern uint PowerSetActiveOverlayScheme(ref Guid scheme);
    [DllImport("powrprof.dll")]
    static extern uint PowerGetActualOverlayScheme(out Guid scheme);

    static bool ReadMode(string device, int index, out DEVMODE mode) {
        mode = new DEVMODE();
        mode.Size = (ushort)Marshal.SizeOf(typeof(DEVMODE));
        return EnumDisplaySettingsW(device, index, ref mode);
    }

    public static Display[] GetDisplays() {
        var result = new List<Display>();
        var info = new DISPLAY_DEVICE();
        info.Size = Marshal.SizeOf(typeof(DISPLAY_DEVICE));
        for (uint i = 0; EnumDisplayDevicesW(null, i, ref info, 0); i++) {
            DEVMODE now, mode;
            bool attached = (info.StateFlags & 1) != 0;
            if (attached && ReadMode(info.DeviceName, -1, out now) && now.Orientation == 0) {
                uint best = now.Frequency;
                for (int m = 0; ReadMode(info.DeviceName, m, out mode); m++) {
                    bool interlaced = (mode.DisplayFlags & 2) != 0;
                    if (!interlaced && mode.Width == now.Width && mode.Height == now.Height
                        && mode.BitsPerPel == now.BitsPerPel && mode.Frequency > best) best = mode.Frequency;
                }
                // The monitor ID survives driver updates, \\.\DISPLAYn does not.
                var monitor = new DISPLAY_DEVICE();
                monitor.Size = Marshal.SizeOf(typeof(DISPLAY_DEVICE));
                EnumDisplayDevicesW(info.DeviceName, 0, ref monitor, 0);
                result.Add(new Display { Device = info.DeviceName, Monitor = monitor.DeviceID, Width = (int)now.Width, Height = (int)now.Height,
                    Hz = (int)now.Frequency, MaxHz = (int)best });
            }
            info.Size = Marshal.SizeOf(typeof(DISPLAY_DEVICE));
        }
        return result.ToArray();
    }

    // save=false lasts until the next reboot, so a black screen fixes itself.
    public static int SetHz(string device, int width, int height, int hz, bool save) {
        DEVMODE mode;
        if (!ReadMode(device, -1, out mode) || mode.Width != width || mode.Height != height) return -100;
        mode.Frequency = (uint)hz;
        mode.Fields = 0x5C0000;
        int test = ChangeDisplaySettingsExW(device, ref mode, IntPtr.Zero, 2, IntPtr.Zero);
        return test != 0 ? test : ChangeDisplaySettingsExW(device, ref mode, IntPtr.Zero, save ? 1u : 0u, IntPtr.Zero);
    }

    public static Guid GetPowerMode() {
        Guid mode;
        uint error = PowerGetActualOverlayScheme(out mode);
        if (error != 0) throw new System.ComponentModel.Win32Exception((int)error);
        return mode;
    }

    public static void SetPowerMode(Guid mode) {
        uint error = PowerSetActiveOverlayScheme(ref mode);
        if (error != 0) throw new System.ComponentModel.Win32Exception((int)error);
    }
}
'@

$BalancedPlan = '381b4222-f694-41f0-9685-ff5bb260df2e'
$PowerSaverPlan = 'a1841308-3541-4fab-bc81-f71556f20b4a'
$BestPerformance = 'ded574b5-45a0-4f42-8737-46345c09c238'

function Open-RegKey([string]$Path, [switch]$Create) {
    $hive, $sub = $Path -split '\\', 2
    $rootName = @{ HKLM = 'LocalMachine'; HKU = 'Users' }[$hive]
    $root = [Microsoft.Win32.RegistryKey]::OpenBaseKey($rootName, 'Registry64')
    if ($Create) { $root.CreateSubKey($sub) } else { $root.OpenSubKey($sub) }
}

function Get-Reg([string]$Path, [string]$Name) {
    $key = Open-RegKey $Path
    if (-not $key) { return }
    try {
        if ($key.GetValueNames() -notcontains $Name) { return }
        [pscustomobject]@{
            Kind  = [string]$key.GetValueKind($Name)
            Value = $key.GetValue($Name, $null, 'DoNotExpandEnvironmentNames')
        }
    } finally { $key.Close() }
}

function Write-Reg([string]$Path, [string]$Name, [string]$Kind, $Value) {
    if ($Kind -eq 'DWord') { $Value = [int]$Value }
    elseif ($Kind -eq 'QWord') { $Value = [long]$Value }
    elseif ($Kind -eq 'Binary') { $Value = [byte[]]@($Value) }
    elseif ($Kind -eq 'MultiString') { $Value = [string[]]@($Value) }
    else { $Value = [string]$Value }
    $key = Open-RegKey $Path -Create
    try { $key.SetValue($Name, $Value, $Kind) } finally { $key.Close() }
}

function Read-Backup {
    if (Test-Path $BackupFile) {
        foreach ($entry in (Get-Content $BackupFile -Raw -Encoding UTF8 | ConvertFrom-Json).Entries) { $entry }
    }
}

function Write-Backup($Entries) {
    New-Item (Split-Path $BackupFile) -ItemType Directory -Force | Out-Null
    $temp = "$BackupFile.tmp"
    [pscustomobject]@{ Entries = @($Entries) } | ConvertTo-Json -Depth 5 | Set-Content $temp -Encoding UTF8
    Move-Item $temp $BackupFile -Force
}

# The first original wins: a second run must never overwrite it with a tweaked value.
function Save-Original([string]$Type, [string]$Id, $Data) {
    $entries = @(Read-Backup)
    if ($entries | Where-Object { $_.Type -eq $Type -and $_.Id -eq $Id }) { return }
    Write-Backup ($entries + [pscustomobject]@{ Type = $Type; Id = $Id; Data = $Data })
}

function Set-Reg([string]$Path, [string]$Name, [string]$Kind, $Value) {
    $old = Get-Reg $Path $Name
    if ($old -and $old.Kind -eq $Kind -and (@($old.Value) -join ',') -ceq (@($Value) -join ',')) { return $false }
    $data = [pscustomobject]@{ Path = $Path; Name = $Name; Kind = $null; Value = $null }
    if ($old) { $data.Kind = $old.Kind; $data.Value = $old.Value }
    Save-Original 'Reg' "$Path|$Name" $data
    Write-Reg $Path $Name $Kind $Value
    $true
}

# Reads one Fortnite setting and replaces it when a value is given. Settings the game never wrote stay absent.
function Edit-Fortnite([string]$File, [string]$Name, [string]$Value) {
    if (Get-Process FortniteClient*) { throw 'Fortnite zuerst schließen' }
    # The folder belongs to the user and this runs as admin: one exclusive handle, so the file cannot be swapped for a link between read and write.
    $stream = New-Object IO.FileStream($File, 'Open', 'ReadWrite', 'None')
    try {
        # Latin-1 keeps every byte of a file without BOM intact.
        $reader = New-Object IO.StreamReader($stream, [Text.Encoding]::GetEncoding(28591), $true)
        $text = $reader.ReadToEnd()
        $match = [regex]::Match($text, "(?ms)^\[/Script/FortniteGame\.FortGameUserSettings\](?:(?!^\[).)*?^$Name=([^\r\n]*)")
        if (-not $match.Success) { return }
        $old = $match.Groups[1]
        if ($Value) {
            $stream.SetLength(0)
            $writer = New-Object IO.StreamWriter($stream, $reader.CurrentEncoding)
            $writer.Write($text.Remove($old.Index, $old.Length).Insert($old.Index, $Value))
            $writer.Flush()
        }
        $old.Value
    } finally { $stream.Dispose() }
}

function Get-PowerPlan {
    if ((powercfg /getactivescheme | Out-String) -match '[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}') { $Matches[0] }
}

function Set-PowerPlan([string]$Guid) {
    powercfg /setactive $Guid | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "powercfg meldet Fehler $LASTEXITCODE" }
}

function Test-Battery {
    Add-Type -AssemblyName System.Windows.Forms
    [System.Windows.Forms.SystemInformation]::PowerStatus.PowerLineStatus -eq 'Offline'
}

function Read-Key([string]$Prompt) {
    # Drops keys pressed while the script was busy, so nobody confirms a question unseen.
    try { $Host.UI.RawUI.FlushInputBuffer() } catch { }
    Read-Host $Prompt
}

function Test-BitLocker {
    try {
        $volume = Get-CimInstance Win32_EncryptableVolume -Namespace root/cimv2/Security/MicrosoftVolumeEncryption `
            -Filter "DriveLetter='$env:SystemDrive'"
        [bool]($volume -and $volume.ProtectionStatus -ne 0)
    } catch { $true }
}

# Action returns $true (changed), $false (already fine) or a string (skipped, with the reason).
function Step([string]$Title, [scriptblock]$Action) {
    try {
        $result = & $Action | Select-Object -Last 1
        if ($result -is [string]) { Write-Host "  [-] $Title ($result)" -ForegroundColor DarkGray }
        elseif ($result) { Write-Host "  [+] $Title" -ForegroundColor Green; $Run.Changed++ }
        else { Write-Host "  [=] $Title (schon optimal)" -ForegroundColor Gray }
    } catch {
        Write-Host "  [!] $Title ($($_.Exception.Message))" -ForegroundColor Yellow
    }
}

function Invoke-Tweaks {
    $build = [Environment]::OSVersion.Version.Build
    $cpu = (Get-CimInstance Win32_Processor | Select-Object -First 1).Name
    $gpus = @(Get-CimInstance Win32_VideoController)
    $ramGb = (Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB
    $onBattery = Test-Battery
    $dualCcdX3d = $cpu -match 'Ryzen 9 \d{4}H?X3D'
    $userFolder = (Get-Reg "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$UserSid" 'ProfileImagePath').Value
    $localAppData = [Environment]::ExpandEnvironmentVariables("$userFolder\AppData\Local")
    $fortnite = "$localAppData\FortniteGame\Saved\Config\WindowsClient\GameUserSettings.ini"

    Write-Host "  $($cpu.Trim()) | $(($gpus.Name | Select-Object -Unique) -join ' + ') | $([math]::Round($ramGb)) GB RAM`n"

    Step 'Monitor auf maximale Hz' {
        if ([System.Windows.Forms.SystemInformation]::TerminalServerSession) { return 'Remote-Sitzung' }
        if ($onBattery) { return 'Akkubetrieb, Netzteil anstecken' }
        $changed = $false
        foreach ($display in [PcTweakNative]::GetDisplays()) {
            if ($display.MaxHz -le $display.Hz + 1) { continue }
            Save-Original 'Hz' $display.Monitor $display
            $code = [PcTweakNative]::SetHz($display.Device, $display.Width, $display.Height, $display.MaxHz, $false)
            if ($code -ne 0) {
                Write-Host "      $($display.MaxHz) Hz abgelehnt, Code $code" -ForegroundColor Yellow
                continue
            }
            Write-Host "      $($display.Hz) Hz auf $($display.MaxHz) Hz" -ForegroundColor Green
            [void]$Run.Displays.Add($display)
            $changed = $true
        }
        $changed
    }

    Step 'Energiemodus auf beste Leistung' {
        if ($onBattery) { return 'Akkubetrieb, Netzteil anstecken' }
        $plan = Get-PowerPlan
        $changed = $false
        if ($plan -eq $PowerSaverPlan -or ($dualCcdX3d -and $plan -ne $BalancedPlan)) {
            Save-Original 'Plan' 'active' $plan
            Set-PowerPlan $BalancedPlan
            $plan = $BalancedPlan
            $changed = $true
        }
        # Two-chiplet X3D CPUs park the slower cores only in the balanced mode.
        if ($dualCcdX3d) { return $changed }
        if ($plan -ne $BalancedPlan) { return 'eigener Energieplan aktiv' }
        $mode = [PcTweakNative]::GetPowerMode()
        if ($mode -ne $BestPerformance) {
            Save-Original 'PowerMode' 'active' ([string]$mode)
            [PcTweakNative]::SetPowerMode($BestPerformance)
            $changed = $true
        }
        $changed
    }

    Step 'Windows-Spielemodus an' {
        $path = "HKU\$UserSid\Software\Microsoft\GameBar"
        $current = Get-Reg $path 'AutoGameModeEnabled'
        if (-not $current -or $current.Value -ne 0) { return $false }
        Set-Reg $path 'AutoGameModeEnabled' 'DWord' 1
    }

    Step 'Hintergrundaufnahme aus' {
        $path = "HKU\$UserSid\Software\Microsoft\Windows\CurrentVersion\GameDVR"
        $current = Get-Reg $path 'HistoricalCaptureEnabled'
        if (-not $current -or $current.Value -eq 0) { return $false }
        Set-Reg $path 'HistoricalCaptureEnabled' 'DWord' 0
    }

    Step 'Weniger Latenz in Fenster- und Randlos-Spielen' {
        if ($build -lt 22621) { return 'erst ab Windows 11 22H2' }
        $path = "HKU\$UserSid\Software\Microsoft\DirectX\UserGpuPreferences"
        $current = Get-Reg $path 'DirectXUserGlobalSettings'
        $others = if ($current) { @($current.Value -split ';' | Where-Object { $_ -and $_ -notmatch '^SwapEffectUpgradeEnable=' }) } else { @() }
        if ($current -and $current.Value -match 'SwapEffectUpgradeEnable=1') { return $false }
        Set-Reg $path 'DirectXUserGlobalSettings' 'String' ((@($others) + 'SwapEffectUpgradeEnable=1' -join ';') + ';')
    }

    Step 'GPU-Planung per Hardware (für DLSS Frame Generation)' {
        if (-not ($gpus.Name -match 'RTX [45]0\d0')) { return 'nur für RTX 40 und 50' }
        Set-Reg 'HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'HwSchMode' 'DWord' 2
    }

    Step 'Alle Spiele auf der schnellen Grafikkarte' {
        if (@($gpus.Name -match 'NVIDIA|AMD|Radeon|Intel').Count -lt 2) { return 'nur eine Grafikkarte' }
        $path = "HKU\$UserSid\Software\Microsoft\DirectX\UserGpuPreferences"
        # Windows keeps its own list of every game it has seen running.
        $store = "HKU\$UserSid\System\GameConfigStore\Children"
        $key = Open-RegKey $store
        $changed = $false
        foreach ($id in $(if ($key) { $key.GetSubKeyNames() })) {
            $game = (Get-Reg "$store\$id" 'MatchedExeFullPath').Value
            if (-not $game) { continue }
            $current = (Get-Reg $path $game).Value
            if ($current -match 'GpuPreference=') { continue }
            $settings = @("$current" -split ';' | Where-Object { $_ }) + 'GpuPreference=2'
            if (Set-Reg $path $game 'String' (($settings -join ';') + ';')) {
                Write-Host "      $(Split-Path $game -Leaf)" -ForegroundColor Green
                $changed = $true
            }
        }
        $changed
    }

    Step 'Fortnite: VSync, Unschärfe und 60-FPS-Grenze aus, Reflex an' {
        if (-not (Test-Path $fortnite)) { return 'nicht installiert' }
        if ((Get-Item $fortnite).IsReadOnly) { return 'Einstellungen sind schreibgeschützt' }
        $wanted = [ordered]@{ bUseVSync = 'True', 'False'; bMotionBlur = 'True', 'False' }
        # 0 = off, 1 = on, 2 = on + boost.
        if ($gpus.Name -match 'NVIDIA') { $wanted.LatencyTweak2 = '0', '1' }
        $limit = Edit-Fortnite $fortnite 'FrameRateLimit'
        $hz = [int]([PcTweakNative]::GetDisplays() | Measure-Object Hz -Maximum).Maximum
        # Higher limits are left alone: 237 on a 240 Hz monitor is a deliberate choice.
        if ($hz -gt 61 -and ($limit -as [double]) -gt 0 -and ($limit -as [double]) -le 60) { $wanted.FrameRateLimit = $limit, "$hz.000000" }
        $changed = $false
        foreach ($name in $wanted.Keys) {
            $bad, $good = $wanted[$name]
            if ((Edit-Fortnite $fortnite $name) -ne $bad) { continue }
            Save-Original 'Fortnite' $name ([pscustomobject]@{ File = $fortnite; Name = $name; Value = $bad })
            [void](Edit-Fortnite $fortnite $name $good)
            Write-Host "      $name $bad auf $good" -ForegroundColor Green
            $changed = $true
        }
        $changed
    }

    Step 'Launcher und Updater nicht mehr im Autostart' {
        $unneeded = '^(Steam|EpicGamesLauncher|EADM|EALauncher|GogGalaxy|RiotClient|Battle\.net|Ubisoft.*|Spotify|' +
            'MicrosoftEdgeAutoLaunch_.*|GoogleChromeAutoLaunch_.*|Opera.*|CCleaner.*|' +
            'AdobeAAMUpdater.*|SunJavaUpdateSched|iTunesHelper)$'
        $approved = 'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved'
        $sources = @(
            @("HKU\$UserSid\Software\Microsoft\Windows\CurrentVersion\Run", "HKU\$UserSid\$approved\Run"),
            @('HKLM\Software\Microsoft\Windows\CurrentVersion\Run', "HKLM\$approved\Run"),
            @('HKLM\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run', "HKLM\$approved\Run32")
        )
        $changed = $false
        foreach ($source in $sources) {
            $key = Open-RegKey $source[0]
            if (-not $key) { continue }
            foreach ($name in ($key.GetValueNames() -match $unneeded)) {
                $state = Get-Reg $source[1] $name
                # An odd first byte means the entry is already disabled.
                if ($state -and @($state.Value)[0] % 2 -eq 1) { continue }
                if (Set-Reg $source[1] $name 'Binary' ([byte[]](3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))) {
                    Write-Host "      $name" -ForegroundColor Green
                    $changed = $true
                }
            }
            $key.Close()
        }

        $packages = "HKU\$UserSid\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData"
        $key = Open-RegKey $packages
        $names = if ($key) { $key.GetSubKeyNames() -match '^(SpotifyAB\.SpotifyMusic|Microsoft\.GamingApp|Microsoft\.Copilot)_' }
        foreach ($name in $names) {
            foreach ($task in $key.OpenSubKey($name).GetSubKeyNames()) {
                # State 2 = on, 1 = switched off by the user.
                $state = Get-Reg "$packages\$name\$task" 'State'
                if ($state -and $state.Value -eq 2 -and (Set-Reg "$packages\$name\$task" 'State' 'DWord' 1)) {
                    Write-Host "      $(($name -split '[._]')[1])" -ForegroundColor Green
                    $changed = $true
                }
            }
        }
        $changed
    }

    Step 'Windows-Updates nicht mehr an fremde PCs hochladen' {
        Set-Reg 'HKU\S-1-5-20\Software\Microsoft\Windows\CurrentVersion\DeliveryOptimization\Settings' 'DownloadMode' 'DWord' 0
    }

    Step 'Transparenz-Effekte aus' {
        if ($ramGb -gt 9) { return 'nur bei wenig RAM nötig' }
        Set-Reg "HKU\$UserSid\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize" 'EnableTransparency' 'DWord' 0
    }

    Step 'Reparatur: SSD-TRIM' {
        $path = 'HKLM\SYSTEM\CurrentControlSet\Control\FileSystem'
        $current = Get-Reg $path 'DisableDeleteNotification'
        if (-not $current -or $current.Value -eq 0) { return $false }
        Set-Reg $path 'DisableDeleteNotification' 'DWord' 0
    }

    Step 'Reparatur: Auslagerungsdatei' {
        $path = 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management'
        $current = Get-Reg $path 'PagingFiles'
        if ($current -and (@($current.Value) -join '').Trim()) { return $false }
        Set-Reg $path 'PagingFiles' 'MultiString' @('?:\pagefile.sys')
    }

    Step 'Reparatur: erzwungener HPET-Timer' {
        $forced = @(bcdedit /enum '{current}') -match '^useplatformclock\s+(Yes|Ja)\b'
        if (-not $forced) { return $false }
        if (Test-BitLocker) { return 'BitLocker aktiv, Boot-Einstellungen bleiben unberührt' }
        Save-Original 'Hpet' 'useplatformclock' $true
        bcdedit /deletevalue '{current}' useplatformclock | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "bcdedit meldet Fehler $LASTEXITCODE" }
        $true
    }

    try { $Run.Hints = @(Get-Hints $cpu $gpus) } catch { }
}

function Get-Hints([string]$Cpu, $Gpus) {
    $isDesktop = -not (Get-CimInstance Win32_Battery)
    $discrete = @($Gpus | Where-Object { $_.Name -match 'GeForce|Radeon RX|Arc.* [AB]\d{3}' })

    if ($Gpus.Name -match 'Basic Display|Basic Render') { 'Grafiktreiber fehlt. Treiber vom GPU-Hersteller installieren: riesiger FPS-Gewinn.' }
    foreach ($gpu in $discrete) {
        if ($gpu.DriverDate -and $gpu.DriverDate -lt (Get-Date).AddMonths(-9)) {
            $site = if ($gpu.Name -match 'GeForce') { 'nvidia.com/drivers' } elseif ($gpu.Name -match 'Radeon') { 'amd.com/support' } else { 'intel.com/support' }
            "Grafiktreiber ist von $($gpu.DriverDate.ToString('MM.yyyy')). Neuer Treiber: $site"
        }
    }
    if ($isDesktop -and $discrete -and -not ($discrete | Where-Object CurrentHorizontalResolution)) {
        'Monitor hängt am Mainboard statt an der Grafikkarte. Kabel umstecken: riesiger FPS-Gewinn.'
    }

    # Resizable BAR is off when the CPU sees only the classic 256 MiB window of the card.
    $smi = "$env:SystemRoot\System32\nvidia-smi.exe"
    if ($Gpus.Name -match 'RTX [345]0\d0' -and (Test-Path $smi) -and
        (& $smi -q -d MEMORY | Out-String) -match 'BAR1 Memory Usage\s+Total\s+:\s+(\d+) MiB' -and [int]$Matches[1] -le 256) {
        'Resizable BAR ist aus. Im BIOS einschalten: bringt in vielen Spielen etwas mehr FPS.'
    }

    # Older builds lack the branch prediction fix for Ryzen (KB5041587).
    $windows = 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    if ($Cpu -match 'Ryzen' -and (Get-Reg $windows 'CurrentBuildNumber').Value -in '22621', '22631' -and (Get-Reg $windows 'UBR').Value -lt 4112) {
        'Windows ist veraltet. Windows Update ausführen: macht Ryzen ab Serie 5000 in Spielen schneller.'
    }

    $ram = @(Get-CimInstance Win32_PhysicalMemory)
    $mhz = ($ram | Measure-Object ConfiguredClockSpeed -Minimum).Minimum
    $type = ($ram | Select-Object -First 1).SMBIOSMemoryType
    if ($isDesktop -and $mhz -and (($type -eq 26 -and $mhz -le 2666) -or ($type -eq 34 -and $mhz -le 5600))) {
        "RAM läuft mit $mhz MT/s. Steht auf dem Riegel mehr: XMP oder EXPO im BIOS einschalten, bringt oft deutlich mehr FPS."
    }
    if ($isDesktop -and $ram.Count -eq 1) { 'Nur ein RAM-Riegel verbaut. Zwei gleiche Riegel bringen deutlich mehr FPS.' }

    try {
        $volume = Get-Volume -DriveLetter $env:SystemDrive[0]
        if ($volume.SizeRemaining / $volume.Size -lt 0.1) { "Laufwerk $env:SystemDrive ist fast voll. Mindestens 10 % frei halten." }
        $disk = (Get-Partition -DriveLetter $env:SystemDrive[0]).DiskNumber
        if ((Get-PhysicalDisk | Where-Object DeviceId -eq $disk).MediaType -eq 'HDD') { 'Windows liegt auf einer Festplatte. Eine SSD ist das beste Upgrade.' }
        $route = Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Sort-Object { $_.RouteMetric + $_.InterfaceMetric } | Select-Object -First 1
        if ($isDesktop -and (Get-NetAdapter -InterfaceIndex $route.InterfaceIndex).PhysicalMediaType -match '802\.11') {
            'Internet läuft über WLAN. Ein LAN-Kabel senkt Ping und Aussetzer.'
        }
    } catch { }
    if ($Gpus.Name -match 'GeForce') { 'NVIDIA Reflex in jedem Spiel einschalten, das es anbietet: senkt die Eingabe-Latenz am stärksten.' }
    if ($Gpus.Name -match 'Radeon RX') { 'Radeon Anti-Lag in der AMD Software einschalten: senkt die Eingabe-Latenz.' }
    if ((Test-Path $fortnite) -and -not (Select-String -LiteralPath $fortnite -Pattern '^PreferredFeatureLevel=es31' -Quiet)) {
        'Fortnite: Rendering-Modus "Leistung" bringt die meisten FPS, vereinfacht aber die Grafik.'
    }
    if (Test-Path "$localAppData\Discord") {
        'Discord: Spiel-Overlay ausschalten, wenn es niemand braucht. Hardwarebeschleunigung nur bei Rucklern ausschalten.'
    }
}

function Invoke-Undo {
    $failed = @()
    $entries = @(Read-Backup)
    [array]::Reverse($entries)
    foreach ($entry in $entries) {
        $data = $entry.Data
        try {
            switch ($entry.Type) {
                'Reg' {
                    if ($data.Kind) { Write-Reg $data.Path $data.Name $data.Kind $data.Value }
                    else {
                        $key = Open-RegKey $data.Path -Create
                        $key.DeleteValue($data.Name, $false)
                        $key.Close()
                    }
                }
                'Plan' { Set-PowerPlan $data }
                'PowerMode' {
                    # Windows keeps one mode for mains and one for battery; only the mains one was changed.
                    if (Test-Battery) { throw 'Netzteil anstecken' }
                    [PcTweakNative]::SetPowerMode($data)
                }
                'Hz' {
                    $display = [PcTweakNative]::GetDisplays() | Where-Object Monitor -eq $data.Monitor | Select-Object -First 1
                    if (-not $display) { throw 'Monitor nicht angeschlossen' }
                    $code = [PcTweakNative]::SetHz($display.Device, $data.Width, $data.Height, $data.Hz, $true)
                    if ($code -eq -100) { throw "Auflösung zuerst auf $($data.Width) x $($data.Height) stellen" }
                    if ($code -ne 0) { throw "Monitor-Fehler $code" }
                }
                'Fortnite' { if (Test-Path $data.File) { [void](Edit-Fortnite $data.File $data.Name $data.Value) } }
                'Hpet' {
                    if (Test-BitLocker) { throw 'BitLocker aktiv' }
                    bcdedit /set '{current}' useplatformclock true | Out-Null
                    if ($LASTEXITCODE -ne 0) { throw "bcdedit meldet Fehler $LASTEXITCODE" }
                }
            }
        } catch {
            Write-Host "  [!] $($entry.Id) ($($_.Exception.Message))" -ForegroundColor Yellow
            $failed = @($entry) + $failed
        }
    }
    if ($failed) { Write-Backup $failed } else { Remove-Item $BackupFile }
    $Run.Changed = $entries.Count - $failed.Count
}

function Invoke-Main {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    if (-not $UserSid) {
        # A child or guest account opens the admin window with someone else's login. The desktop shows whose settings are meant.
        $desktop = @(Get-CimInstance Win32_Process -Filter "Name='explorer.exe' AND SessionId=$((Get-Process -Id $PID).SessionId)" |
            Invoke-CimMethod -MethodName GetOwnerSid | Select-Object -ExpandProperty Sid -Unique)
        $UserSid = if ($desktop.Count -eq 1) { $desktop[0] } else { $identity.User.Value }
    }
    if ($UserSid -notmatch '^S-1-[\d-]+$') { throw 'Ungültige Benutzer-SID.' }
    if ([Environment]::OSVersion.Version.Build -lt 19041) { throw 'Windows zu alt. Nötig ist Windows 10 Version 2004 oder neuer.' }

    $isAdmin = ([Security.Principal.WindowsPrincipal]$identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdmin -or $PSVersionTable.PSEdition -eq 'Core') {
        # The SID keeps user settings on the right account when someone else's admin login is used.
        # GitHub sometimes answers 503, and the new window would close before anyone can read the error.
        $command = "foreach (`$i in 1..5) { try { `$code = irm '$Url'; break } catch { sleep 3 } }; " +
            "if (`$code) { & ([scriptblock]::Create(`$code)) -UserSid '$UserSid' } else { Read-Host 'Download fehlgeschlagen. Befehl nochmal starten' }"
        try {
            Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"$command`""
            Write-Host 'Weiter geht es im neuen Fenster.' -ForegroundColor Cyan
        } catch { throw 'Es fehlen Administrator-Rechte. Rechtsklick auf den Start-Knopf, "Terminal (Administrator)" oder "PowerShell (Administrator)" öffnen und den Befehl dort einfügen.' }
        return
    }

    # Program Files: only admins can write there, so nobody can plant a forged backup.
    $BackupFile = "$env:ProgramFiles\pc-tweak\backup.json"
    $Run = @{ Changed = 0; Displays = New-Object Collections.ArrayList; Hints = @() }
    Add-Type -TypeDefinition $NativeCode -IgnoreWarnings

    Write-Host "`n  PC-TWEAK`n" -ForegroundColor Cyan
    $undo = $false
    if (Test-Path $BackupFile) {
        $undo = (Read-Key '  Schon getweakt. Enter = nochmal prüfen, Z + Enter = alles zurücksetzen') -match '^\s*z'
    } else {
        Write-Host '  Wiederherstellungspunkt wird erstellt, kurz warten ...' -ForegroundColor DarkGray
        # Windows only warns and creates nothing when it already has a restore point from the last 24 hours. That one is good enough.
        try { Checkpoint-Computer 'pc-tweak' -RestorePointType MODIFY_SETTINGS -WarningAction SilentlyContinue } catch {
            Write-Host "  Kein Wiederherstellungspunkt möglich ($($_.Exception.Message.Trim())). Alte Werte werden trotzdem gesichert." -ForegroundColor DarkGray
        }
    }
    if ($undo) {
        Invoke-Undo
        $done = if (Test-Path $BackupFile) { 'Nicht alles ließ sich zurücksetzen. Gelbe Hinweise beachten, dann nochmal versuchen.' } else { "Alles zurückgesetzt: $($Run.Changed) Einstellungen." }
    } else {
        Invoke-Tweaks
        $done = "Fertig: $($Run.Changed) Änderungen. Rückgängig machen: gleichen Befehl nochmal starten, dann Z."
        if ($Run.Changed -eq 0) { $done = 'Nichts zu ändern.' }
    }

    if ($Run.Hints) {
        Write-Host "`n  Das kann kein Script, bringt aber viel:" -ForegroundColor Cyan
        foreach ($hint in $Run.Hints) { Write-Host "  - $hint" -ForegroundColor Yellow }
    }
    Write-Host "`n  $done" -ForegroundColor Green
    if ($Run.Changed -eq 0) {
        Read-Key '  Enter = fertig' | Out-Null
        return
    }
    # Needs an explicit J: a blind Enter in front of a black monitor must not make the new rate permanent.
    if ($Run.Displays.Count -and (Read-Key '  Zeigen alle Monitore ein normales Bild? J + Enter = neue Hz behalten') -match '^\s*j') {
        foreach ($display in $Run.Displays) {
            [void][PcTweakNative]::SetHz($display.Device, $display.Width, $display.Height, $display.MaxHz, $true)
        }
    }
    Read-Key '  Offene Sachen speichern. Enter = PC neu starten' | Out-Null
    Restart-Computer -Force
}

try { Invoke-Main } catch {
    Write-Host "`n  Abgebrochen: $($_.Exception.Message)" -ForegroundColor Red
    Read-Host '  Enter = fertig' | Out-Null
}
