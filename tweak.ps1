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

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    static extern uint GetFinalPathNameByHandleW(Microsoft.Win32.SafeHandles.SafeFileHandle file, System.Text.StringBuilder path, uint length, uint flags);

    // Where an open file really is, after following every link.
    public static string RealPath(Microsoft.Win32.SafeHandles.SafeFileHandle file) {
        var path = new System.Text.StringBuilder(32768);
        GetFinalPathNameByHandleW(file, path, 32768, 0);
        return path.ToString();
    }

    // Function IDs and struct offsets come from NVIDIA's public SDK: github.com/NVIDIA/nvapi
    [DllImport("nvapi64.dll", EntryPoint = "nvapi_QueryInterface"), DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    static extern IntPtr NvFind(uint id);
    delegate int NvInit();
    delegate int NvOpen(out IntPtr session);
    delegate int NvSession(IntPtr session);
    delegate int NvProfile(IntPtr session, out IntPtr profile);
    delegate int NvGet(IntPtr session, IntPtr profile, uint id, IntPtr setting);
    delegate int NvSet(IntPtr session, IntPtr profile, IntPtr setting);
    delegate int NvDelete(IntPtr session, IntPtr profile, uint id);

    static T Nv<T>(uint id) where T : class {
        IntPtr function = NvFind(id);
        if (function == IntPtr.Zero) throw new NotSupportedException("NVIDIA-Treiber zu alt");
        return Marshal.GetDelegateForFunctionPointer(function, typeof(T)) as T;
    }

    static void NvCheck(int status) {
        if (status != 0) throw new InvalidOperationException("NVIDIA-Treiber meldet Fehler " + status);
    }

    static void NvClear(IntPtr setting) {
        Marshal.Copy(new byte[12320], 0, setting, 12320);
        Marshal.WriteInt32(setting, 0x10000 | 12320);
    }

    // Returns what the user has set for all games, -1 = nothing. Writes values when given, -1 = back to the driver default.
    public static long[] Nvidia(uint[] ids, long[] values) {
        var old = new long[ids.Length];
        IntPtr session, profile, setting = Marshal.AllocHGlobal(12320);
        try {
            NvCheck(Nv<NvInit>(0x0150e828)());
            NvCheck(Nv<NvOpen>(0x0694d52e)(out session));
            try {
                NvCheck(Nv<NvSession>(0x375dbd6b)(session));
                NvCheck(Nv<NvProfile>(0xda8466a0)(session, out profile));
                for (int i = 0; i < ids.Length; i++) {
                    NvClear(setting);
                    int status = Nv<NvGet>(0x73bf8338)(session, profile, ids[i], setting);
                    if (status != -160) NvCheck(status);
                    // Location 3 and "predefined" mark values that come from NVIDIA and not from the user.
                    bool own = status == 0 && Marshal.ReadInt32(setting, 4108) != 3 && Marshal.ReadInt32(setting, 4112) == 0;
                    old[i] = own ? (long)(uint)Marshal.ReadInt32(setting, 8220) : -1;
                    if (values == null || values[i] == old[i]) continue;
                    if (values[i] < 0) { NvCheck(Nv<NvDelete>(0xe4a26362)(session, profile, ids[i])); continue; }
                    NvClear(setting);
                    Marshal.WriteInt32(setting, 4100, (int)ids[i]);
                    Marshal.WriteInt32(setting, 8220, (int)values[i]);
                    NvCheck(Nv<NvSet>(0x577dd202)(session, profile, setting));
                }
                if (values != null) NvCheck(Nv<NvSession>(0xfcbc7e14)(session));
            } finally { Nv<NvSession>(0xdad9cff8)(session); }
        } finally { Marshal.FreeHGlobal(setting); }
        return old;
    }

    // Slots are positions in AMD's public interface tables, unchanged since SDK 1.0: github.com/GPUOpen-LibrariesAndSDKs/ADLX
    [DllImport("amdadlx64.dll"), DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    static extern int ADLXQueryFullVersion(out ulong version);
    [DllImport("amdadlx64.dll"), DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    static extern int ADLXInitialize(ulong version, out IntPtr system);
    [DllImport("amdadlx64.dll"), DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    static extern int ADLXTerminate();
    delegate int AmdCall(IntPtr self);
    delegate int AmdGet(IntPtr self, out IntPtr result);
    delegate int AmdAt(IntPtr self, uint index, out IntPtr result);
    delegate int AmdFor(IntPtr self, IntPtr gpu, out IntPtr result);
    delegate int AmdCast(IntPtr self, [MarshalAs(UnmanagedType.LPWStr)] string id, out IntPtr result);
    delegate int AmdIs(IntPtr self, out byte result);
    delegate int AmdLevel(IntPtr self, out int result);
    delegate int AmdSet(IntPtr self, byte value);

    static T Amd<T>(IntPtr item, int slot) where T : class {
        return Marshal.GetDelegateForFunctionPointer(Marshal.ReadIntPtr(Marshal.ReadIntPtr(item), slot * IntPtr.Size), typeof(T)) as T;
    }

    // 0 to 2 mean done or already done.
    static void AmdCheck(int status) {
        if (status > 2) throw new InvalidOperationException("AMD-Treiber meldet Fehler " + status);
    }

    // Without cards: returns those where Anti-Lag is off and may go on. With cards: switches it there.
    public static string[] AntiLag(string[] cards, bool on) {
        var found = new System.Collections.Generic.List<string>();
        var held = new System.Collections.Generic.List<IntPtr>();
        ulong version;
        IntPtr system, gpus, services;
        AmdCheck(ADLXQueryFullVersion(out version));
        if (version >> 48 > 2) throw new NotSupportedException("AMD-Treiber ist neuer als dieses Script");
        AmdCheck(ADLXInitialize(version, out system));
        try {
            AmdCheck(Amd<AmdGet>(system, 1)(system, out gpus));
            held.Add(gpus);
            AmdCheck(Amd<AmdGet>(system, 7)(system, out services));
            held.Add(services);
            int count = Amd<AmdCall>(gpus, 3)(gpus);
            for (uint i = 0; i < count; i++) {
                IntPtr gpu, name, antiLag, plus, chill;
                byte yes;
                int level;
                AmdCheck(Amd<AmdAt>(gpus, 11)(gpus, i, out gpu));
                held.Add(gpu);
                AmdCheck(Amd<AmdGet>(gpu, 9)(gpu, out name));
                string card = Marshal.PtrToStringAnsi(name);
                if (cards != null && Array.IndexOf(cards, card) < 0) continue;
                if (Amd<AmdFor>(services, 3)(services, gpu, out antiLag) > 2) continue;
                held.Add(antiLag);
                if (cards != null) { AmdCheck(Amd<AmdSet>(antiLag, 5)(antiLag, (byte)(on ? 1 : 0))); continue; }
                if (Amd<AmdIs>(antiLag, 3)(antiLag, out yes) > 2 || yes == 0) continue;
                AmdCheck(Amd<AmdIs>(antiLag, 4)(antiLag, out yes));
                if (yes != 0) continue;
                // Anti-Lag+ once got players banned, so only the plain version is ever switched on.
                if (Amd<AmdCast>(antiLag, 2)(antiLag, "IADLX3DAntiLag1", out plus) <= 2) {
                    held.Add(plus);
                    AmdCheck(Amd<AmdLevel>(plus, 6)(plus, out level));
                    if (level != 0) continue;
                }
                // Anti-Lag would switch off Radeon Chill, which somebody set up on purpose.
                if (Amd<AmdFor>(services, 4)(services, gpu, out chill) <= 2) {
                    held.Add(chill);
                    if (Amd<AmdIs>(chill, 4)(chill, out yes) <= 2 && yes != 0) continue;
                }
                found.Add(card);
            }
        } finally {
            foreach (var item in held) Amd<AmdCall>(item, 1)(item);
            ADLXTerminate();
        }
        return found.ToArray();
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

# Reads one value in a game's config file and replaces it when a new one is given. $Prefix is a regex for everything in front of the value.
# Settings the game never wrote stay absent.
function Edit-Game([string]$File, [string]$Process, [string]$Prefix, [string]$Value) {
    # A running game would write its old settings back.
    if (Get-Process $Process -ErrorAction SilentlyContinue) { throw 'Spiel zuerst schließen' }
    # The folder belongs to the user and this runs as admin: one exclusive handle, checked to be no link to some other file.
    $stream = New-Object IO.FileStream($File, 'Open', 'ReadWrite', 'None')
    try {
        if ([PcTweakNative]::RealPath($stream.SafeFileHandle) -ne "\\?\$File") { throw 'Datei ist nur eine Verknüpfung' }
        # Latin-1 keeps every byte of a file without BOM intact.
        $reader = New-Object IO.StreamReader($stream, [Text.Encoding]::GetEncoding(28591), $true)
        $text = $reader.ReadToEnd()
        $match = [regex]::Match($text, "(?ms)$Prefix(?<value>[^\r\n`"<]*)")
        if (-not $match.Success) { return }
        $old = $match.Groups['value']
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
    $documents = "$((Get-Reg "HKU\$UserSid\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders" 'Personal').Value)".Replace('%USERPROFILE%', $userFolder)
    $steam = (Get-Reg 'HKLM\SOFTWARE\WOW6432Node\Valve\Steam' 'InstallPath').Value
    $fortnite = "$localAppData\FortniteGame\Saved\Config\WindowsClient\GameUserSettings.ini"
    $nvidia = [bool]($gpus.Name -match 'NVIDIA')
    $amd = [bool]($gpus.Name -match 'AMD|Radeon')

    Write-Host "  $($cpu.Trim()) | $(($gpus.Name | Select-Object -Unique) -join ' + ') | $([math]::Round($ramGb)) GB RAM`n"

    $renderer = try { Edit-Game $fortnite 'FortniteClient*' '^PreferredFeatureLevel=' } catch { }
    $maxFps = $renderer -and $renderer -ne 'es31' -and
        (Read-Key '  Fortnite auf maximale FPS stellen? Die Grafik wird schlichter. J + Enter = ja, nur Enter = nein') -match '^\s*j'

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

    Step 'NVIDIA-Treiber: weniger Latenz in allen Spielen' {
        if (-not $nvidia -or -not (Test-Path "$env:SystemRoot\System32\nvapi64.dll")) { return 'keine NVIDIA-Karte' }
        # Low Latency Mode "On": at most one frame waits in the queue. The second ID only makes the NVIDIA app show it.
        $ids = 0x007BA09E, 0x0005F543
        $old = [PcTweakNative]::Nvidia($ids, $null)
        if ($old[0] -eq 1) { return $false }
        Save-Original 'Nvidia' 'latency' ([pscustomobject]@{ Ids = $ids; Values = $old })
        [void][PcTweakNative]::Nvidia($ids, (1, 1))
        $true
    }

    Step 'AMD-Treiber: Anti-Lag an' {
        if (-not $amd -or -not (Test-Path "$env:SystemRoot\System32\amdadlx64.dll")) { return 'keine AMD-Karte' }
        $cards = @([PcTweakNative]::AntiLag($null, $true))
        if (-not $cards) { return 'schon an oder nicht möglich' }
        Save-Original 'AntiLag' 'cards' ([pscustomobject]@{ Cards = $cards })
        [void][PcTweakNative]::AntiLag($cards, $true)
        $true
    }

    Step 'Spiele: VSync und 60-FPS-Grenzen aus, Reflex oder Anti-Lag an' {
        $hz = [int]([PcTweakNative]::GetDisplays() | Measure-Object Hz -Maximum).Maximum
        $unreal = '^\[[^\]\r\n]*UserSettings\](?:(?!^\[).)*?^'
        # Each rule: name, regex in front of the value, regex for a bad value, good value.
        $games = @(
            @{ Name = 'Fortnite'; Process = 'FortniteClient*'; Files = $fortnite; Rules = @(
                @('Unschärfe aus', "${unreal}bMotionBlur=", '^True$', 'False'),
                @('Reflex an', "${unreal}LatencyTweak2=", $(if ($maxFps) { '^[01]$' } else { '^0$' }), $(if ($maxFps) { '2' } else { '1' })),
                # Higher limits are left alone: 237 on a 240 Hz monitor is a deliberate choice.
                @('FPS-Grenze weg', "${unreal}FrameRateLimit=", '^([1-9]|[1-5]\d|60)(\.0+)?$', "$hz.000000"),
                @('Leistungsmodus an', '^PreferredFeatureLevel=', '^(?!es31)', 'es31'),
                @('Leistungsmodus: einfache Modelle', '^\[PerformanceMode\](?:(?!^\[).)*?^MeshQuality=', '^[1-9]$', '0')) },
            # Valorant, PUBG, Marvel Rivals and most other Unreal Engine games.
            @{ Process = '*-Shipping'; Files = "$localAppData\*\Saved\Config\*\GameUserSettings.ini", "$localAppData\*\Saved\Config\*\*\GameUserSettings.ini"
                Rules = @(, @('VSync aus', "${unreal}bUseVSync=", '^True$', 'False')) },
            @{ Name = 'Counter-Strike 2'; Process = 'cs2'; Files = "$steam\userdata\*\730\local\cfg\cs2_video.txt"
                Rules = @(, @('VSync aus', '^\s*"setting\.mat_vsync"\s+"', '^1$', '0')) },
            @{ Name = 'Apex Legends'; Process = 'r5apex*'; Files = "$userFolder\Saved Games\Respawn\Apex\local\videoconfig.txt"
                Rules = @(, @('VSync aus', '^\s*"setting\.mat_vsync_mode"\s+"', '^[1-9]$', '0')) },
            @{ Name = 'Overwatch'; Process = 'Overwatch'; Files = "$documents\Overwatch\Settings\Settings_v0.ini"; Rules = @(
                @('VSync aus', '^VerticalSyncEnabled = "', '^1$', '0'),
                @('Reflex an', '^ReflexMode = "', '^0$', '1')) },
            @{ Name = 'Rainbow Six Siege'; Process = 'RainbowSix*'; Files = "$documents\My Games\Rainbow Six - Siege\*\GameSettings.ini"; Rules = @(
                @('VSync aus', '^VSync=', '^[12]$', '0'),
                @('Reflex an', '^NVReflex=', '^0$', '1')) },
            @{ Name = 'Battlefield 6'; Process = 'bf6*'; Files = "$documents\Battlefield 6\settings\PROFSAVE_profile", "$documents\Battlefield 6\settings\*\PROFSAVE_profile"; Rules = @(
                @('VSync aus', '^GstRender\.VSyncMode ', '^[1-9]$', '0'),
                @('Reflex an', '^GstRender\.NvidiaLowLatency ', '^0$', '1'),
                @('Anti-Lag an', '^GstRender\.AMDLowLatency ', '^0$', '1'),
                @('XeLL an', '^GstRender\.IntelLowLatency ', '^0$', '1')) },
            @{ Name = 'Rocket League'; Process = 'RocketLeague'; Files = "$documents\My Games\Rocket League\TAGame\Config\TASystemSettings.ini"
                Rules = @(, @('VSync aus', '^\[SystemSettings\](?:(?!^\[).)*?^UseVsync=', '^True$', 'False')) },
            @{ Name = 'Minecraft'; Process = 'Minecraft*'; Files = "$userFolder\AppData\Roaming\.minecraft\options.txt"; Rules = @(
                @('VSync aus', '^enableVsync:', '^true$', 'false'),
                # 260 means unlimited.
                @('FPS-Grenze weg', '^maxFps:', '^([1-9]\d|1[01]\d|120)$', '260')) },
            # -1 is the default and means 60. The game accepts up to 240.
            @{ Name = 'Roblox'; Process = 'RobloxPlayer*'; Files = "$localAppData\Roblox\GlobalBasicSettings_*.xml"
                Rules = @(, @('FPS-Grenze weg', '<int name="FramerateCap">', '^(-1|60)$', [string][math]::Min($hz, 240))) }
        )
        $changed = $false
        foreach ($game in $games) {
            # An admin must not follow a Documents folder to another PC.
            $paths = @($game.Files) -match '^[a-z]:\\'
            foreach ($file in $(if ($paths) { Get-Item $paths -Force -ErrorAction SilentlyContinue })) {
                # Some players lock their settings on purpose.
                if ($file.IsReadOnly) { continue }
                $title = if ($game.Name) { $game.Name } else { $file.FullName.Substring($localAppData.Length + 1).Split('\')[0] -replace 'Game$' }
                foreach ($rule in $game.Rules) {
                    $what, $prefix, $bad, $good = $rule
                    if (($what -match '^Reflex' -and -not $nvidia) -or ($what -match '^Anti-Lag' -and -not $amd) -or
                        ($what -match '^XeLL' -and -not ($gpus.Name -match 'Arc')) -or ($what -match '^FPS' -and $hz -le 61) -or
                        ($what -match '^Leistung' -and -not $maxFps)) { continue }
                    try {
                        $value = Edit-Game $file.FullName $game.Process $prefix
                        if ($null -eq $value -or $value -notmatch $bad) { continue }
                        Save-Original 'Game' "$title $what $($file.FullName)" ([pscustomobject]@{ File = $file.FullName; Process = $game.Process; Prefix = $prefix; Value = $value })
                        [void](Edit-Game $file.FullName $game.Process $prefix $good)
                        Write-Host "      ${title}: $what" -ForegroundColor Green
                        $changed = $true
                    } catch {
                        Write-Host "      $title übersprungen: $($_.Exception.GetBaseException().Message)" -ForegroundColor Yellow
                        break
                    }
                }
            }
        }
        $changed
    }

    Step 'Mausbeschleunigung aus' {
        $path = "HKU\$UserSid\Control Panel\Mouse"
        @('MouseSpeed', 'MouseThreshold1', 'MouseThreshold2' | ForEach-Object { Set-Reg $path $_ 'String' '0' }) -contains $true
    }

    Step 'Einrast-Tasten-Fenster beim Spielen aus' {
        $changed = $false
        foreach ($name in 'StickyKeys', 'Keyboard Response', 'ToggleKeys') {
            $path = "HKU\$UserSid\Control Panel\Accessibility\$name"
            $flags = [int](Get-Reg $path 'Flags').Value
            # Bit 1 = in use, so somebody needs it. Bit 4 = keyboard shortcut, like pressing Shift five times.
            if (($flags -band 5) -eq 4 -and (Set-Reg $path 'Flags' 'String' ($flags -bxor 4))) { $changed = $true }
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

    # Streamed, so one failing check cannot swallow the hints before it.
    try { Get-Hints $cpu $gpus | ForEach-Object { $Run.Hints += $_ } } catch { }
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
    if ($discrete -and -not ($discrete | Where-Object CurrentHorizontalResolution)) {
        if ($isDesktop) { 'Monitor hängt am Mainboard statt an der Grafikkarte. Kabel umstecken: riesiger FPS-Gewinn.' }
        else { 'Das Bild läuft über die Sparsam-Grafik. Falls vorhanden, im Programm des Laptop-Herstellers "dGPU", "Ultimate" oder "MUX" einschalten: mehr FPS.' }
    }
    foreach ($gpu in $(if ($isDesktop) { $discrete | Where-Object PNPDeviceID })) {
        $lanes = foreach ($name in 'CurrentLinkWidth', 'MaxLinkWidth') { (Get-PnpDeviceProperty -InstanceId $gpu.PNPDeviceID -KeyName "DEVPKEY_PciDevice_$name" -ErrorAction SilentlyContinue).Data }
        if ($lanes.Count -eq 2 -and $lanes[0] -in 1..4 -and $lanes[1] -ge 8) {
            "Grafikkarte hängt nur an $($lanes[0]) statt $($lanes[1]) PCIe-Leitungen. In den obersten Steckplatz umstecken: mehr FPS."
        }
    }
    if ($Cpu -match 'Ryzen 9 \d{4}H?X3D' -and -not (Get-Service amd3dvcacheSvc -ErrorAction SilentlyContinue)) {
        'AMD-Chipsatztreiber fehlt. Ohne ihn laufen Spiele oft auf den langsameren Kernen: amd.com/support'
    }

    # Resizable BAR is off when the CPU sees only the classic 256 MiB window of the card.
    $smi = "$env:SystemRoot\System32\nvidia-smi.exe"
    if ($Gpus.Name -match 'RTX [345]0\d0' -and (Test-Path $smi) -and
        (& $smi -q -d MEMORY | Out-String) -match 'BAR1 Memory Usage\s+Total\s+:\s+(\d+) MiB' -and [int]$Matches[1] -le 256) {
        'Resizable BAR ist aus. Im BIOS einschalten: bringt in vielen Spielen etwas mehr FPS.'
    }
    $card = $discrete | Where-Object { $_.PNPDeviceID -and $_.Name -match 'RX [679]\d{3}|Arc' } | Select-Object -First 1
    if ($isDesktop -and $card) { try {
        $device = Get-CimInstance Win32_PnPEntity -Filter "DeviceID='$($card.PNPDeviceID.Replace('\', '\\'))'"
        $window = Get-CimAssociatedInstance -InputObject $device -ResultClassName Win32_DeviceMemoryAddress |
            ForEach-Object { $_.EndingAddress - $_.StartingAddress + 1 } | Measure-Object -Maximum
        if ($window.Maximum -eq 256MB) {
            "Resizable BAR ist aus. Im BIOS einschalten: $(if ($card.Name -match 'Arc') { 'Intel Arc verliert sonst bis zu ein Viertel der FPS.' } else { 'bringt in vielen Spielen etwas mehr FPS.' })"
        }
    } catch { } }

    # Older builds lack the branch prediction fix for Ryzen (KB5041587).
    $windows = 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    if ($Cpu -match 'Ryzen' -and (Get-Reg $windows 'CurrentBuildNumber').Value -in '22621', '22631' -and (Get-Reg $windows 'UBR').Value -lt 4112) {
        'Windows ist veraltet. Windows Update ausführen: macht Ryzen ab Serie 5000 in Spielen schneller.'
    }

    $ram = @(Get-CimInstance Win32_PhysicalMemory)
    $mhz = ($ram | Measure-Object ConfiguredClockSpeed -Minimum).Minimum
    $type = ($ram | Select-Object -First 1).SMBIOSMemoryType
    # Most gaming kits carry their speed in the part number: F5-6000J3038F16G, CMK32GX4M2E3200C16, KF560C36-16.
    $rated = switch -Regex ("$(($ram | Select-Object -First 1).PartNumber)".Trim()) {
        '^KF[45](\d\d)C' { [int]$Matches[1] * 100; break }
        '(?:^|\D)([2-9]\d{3})(?:[CJ\s]|$)' { [int]$Matches[1]; break }
    }
    if ($isDesktop -and $mhz -and $rated) {
        # Some boards report half the speed.
        if ($rated -gt $mhz * 1.05 -and [math]::Abs($rated - 2 * $mhz) -gt 100) { "RAM kann $rated MT/s, läuft aber nur mit $mhz. XMP oder EXPO im BIOS einschalten: bringt oft deutlich mehr FPS." }
    } elseif ($isDesktop -and $mhz -and (($type -eq 26 -and $mhz -le 2666) -or ($type -eq 34 -and $mhz -le 5600))) {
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
    if ($Gpus.Name -match 'Radeon RX') { 'AMD Anti-Lag 2 in jedem Spiel einschalten, das es anbietet, z. B. CS2: senkt die Eingabe-Latenz.' }
    if ($Gpus.Name -match 'Arc') { 'Intel XeLL in jedem Spiel einschalten, das es anbietet. Den "Low Latency Mode" im Intel-Treiber auslassen: Er kann viele FPS kosten.' }
    if (Test-Path "$localAppData\Discord") {
        'Discord: Spiel-Overlay ausschalten, wenn es niemand braucht. Hardwarebeschleunigung nur bei Rucklern ausschalten.'
    }

    $seconds = 3
    $before = @{}
    foreach ($process in Get-Process) { $before[$process.Id] = $process.CPU }
    Start-Sleep $seconds
    # Windows' own work, like the scan of this script, ends by itself.
    $programs = Get-Process | Where-Object { $_.Path -and $_.Path -notmatch '\\Windows( Defender)?\\' -and $before[$_.Id] } | Group-Object ProcessName
    foreach ($program in $programs) {
        $used = ($program.Group | ForEach-Object { $_.CPU - $before[$_.Id] } | Measure-Object -Sum).Sum
        $percent = [math]::Round(100 * $used / $seconds / [Environment]::ProcessorCount)
        if ($percent -ge 3) { "$($program.Name) braucht im Hintergrund gerade $percent % der CPU. Vor dem Spielen schließen." }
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
                'Game' { if (Test-Path -LiteralPath $data.File) { [void](Edit-Game $data.File $data.Process $data.Prefix $data.Value) } }
                # Written by versions before 2027.
                'Fortnite' { if (Test-Path $data.File) { [void](Edit-Game $data.File 'FortniteClient*' "^\[/Script/FortniteGame\.FortGameUserSettings\](?:(?!^\[).)*?^$($data.Name)=" $data.Value) } }
                'Nvidia' { [void][PcTweakNative]::Nvidia($data.Ids, $data.Values) }
                'AntiLag' { [void][PcTweakNative]::AntiLag($data.Cards, $false) }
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
