# Runs inside a throwaway Windows VM. Uses tweak.ps1 like a person: open PowerShell, paste, Enter, real UAC, real reboots.
$dir = 'C:\OEM'
. "$dir\state.ps1"
$ProgressPreference = 'SilentlyContinue'
$sha = (Get-Content "$dir\sha.txt" -Raw).Trim()
$url = "https://raw.githubusercontent.com/tjarkpanzenhagen-gif/pc-tweak/$sha/tweak.ps1"
$backup = "$env:ProgramFiles\pc-tweak\backup.json"
$log = "$dir\log.txt"
Add-Type -AssemblyName System.Windows.Forms

Add-Type -ReferencedAssemblies System.Windows.Forms @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class Pc {
    [StructLayout(LayoutKind.Sequential)] struct Info { public short W, H, CurX, CurY; public ushort Attr; public short L, T, R, B, MaxW, MaxH; }
    [StructLayout(LayoutKind.Explicit, Size = 20)] struct Key {
        [FieldOffset(0)] public ushort Type; [FieldOffset(4)] public int Down; [FieldOffset(8)] public ushort Repeat;
        [FieldOffset(10)] public ushort Vk; [FieldOffset(12)] public ushort Scan; [FieldOffset(14)] public ushort Char; [FieldOffset(16)] public uint Ctrl;
    }
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool AttachConsole(int pid);
    [DllImport("kernel32.dll")] static extern bool FreeConsole();
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern IntPtr CreateFileW(string n, uint a, uint s, IntPtr p, uint d, uint f, IntPtr t);
    [DllImport("kernel32.dll")] static extern bool GetConsoleScreenBufferInfo(IntPtr h, out Info i);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool ReadConsoleOutputCharacterW(IntPtr h, StringBuilder b, uint n, uint coord, out uint read);
    [DllImport("kernel32.dll")] static extern bool WriteConsoleInputW(IntPtr h, Key[] k, uint n, out uint w);
    [DllImport("user32.dll")] static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);

    [DllImport("user32.dll")] static extern bool SystemParametersInfoW(uint action, uint p, int[] values, uint flags);

    // What Windows really uses right now: both thresholds and the acceleration, not the registry.
    public static string Mouse() {
        var values = new int[3];
        SystemParametersInfoW(3, 0, values, 0);
        return string.Join(" ", values);
    }

    static IntPtr Open(string name) { return CreateFileW(name, 0xC0000000, 3, IntPtr.Zero, 3, 0, IntPtr.Zero); }

    public static string Read(int pid) {
        FreeConsole();
        if (!AttachConsole(pid)) return null;
        IntPtr h = Open("CONOUT$");
        try {
            Info i; if (!GetConsoleScreenBufferInfo(h, out i)) return null;
            var text = new StringBuilder();
            for (int y = 0; y <= i.CurY; y++) {
                var line = new StringBuilder(i.W + 1); uint read;
                ReadConsoleOutputCharacterW(h, line, (uint)i.W, (uint)(y << 16), out read);
                text.AppendLine(line.ToString(0, Math.Min((int)read, line.Length)).TrimEnd());
            }
            return text.ToString();
        } finally { CloseHandle(h); FreeConsole(); }
    }

    public static void Type(int pid, string text) {
        FreeConsole();
        if (!AttachConsole(pid)) return;
        IntPtr h = Open("CONIN$");
        try {
            foreach (char c in text) {
                var k = new Key { Type = 1, Down = 1, Repeat = 1, Char = c, Vk = c == '\r' ? (ushort)13 : (ushort)char.ToUpper(c) };
                var up = k; up.Down = 0; uint w;
                WriteConsoleInputW(h, new[] { k, up }, 2, out w);
            }
        } finally { CloseHandle(h); FreeConsole(); }
    }

    public static void WinX() {
        keybd_event(0x5B, 0, 0, UIntPtr.Zero); keybd_event(0x58, 0, 0, UIntPtr.Zero);
        keybd_event(0x58, 0, 2, UIntPtr.Zero); keybd_event(0x5B, 0, 2, UIntPtr.Zero);
    }
}
'@

function Write-Host([Parameter(ValueFromPipeline)]$Object) {
    process {
        "$(Get-Date -Format HH:mm:ss) $Object" | Add-Content $log -Encoding UTF8
        try { Copy-Item $log '\\host.lan\Data\log.txt' -Force } catch { }
    }
}

function Set-Stage([string]$Name) { Set-Content "$dir\stage.txt" $Name }
function Save-Json($Data, [string]$Name) { $Data | ConvertTo-Json | Set-Content "$dir\$Name.json" -Encoding UTF8 }
function Read-Json([string]$Name) {
    $state = [ordered]@{}
    (Get-Content "$dir\$Name.json" -Raw -Encoding UTF8 | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $state[$_.Name] = $_.Value }
    $state
}

function Get-TweakProcess {
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object CommandLine -match '-UserSid' | Select-Object -First 1
}

# Opens a PowerShell window from the menu behind a right click on the Start button: a = administrator, i = normal.
function Open-Window([string]$MenuKey) {
    $before = @(Get-Process powershell).Id
    [Pc]::WinX()
    Start-Sleep 3
    [System.Windows.Forms.SendKeys]::SendWait($MenuKey)
    for ($i = 0; $i -lt 90; $i++) {
        Start-Sleep 1
        $new = Get-Process powershell | Where-Object Id -notin $before | Select-Object -First 1
        if ($new -and [Pc]::Read($new.Id) -match 'PS [A-Z]:\\[^>]*>\s*$') { return $new.Id }
    }
    throw 'FAILED: no PowerShell window opened'
}

function Send-Command([string]$Command) {
    [System.Windows.Forms.Clipboard]::SetText($Command)
    [System.Windows.Forms.SendKeys]::SendWait('^v')
    Start-Sleep 1
    [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
    Start-Sleep 3
}

function Show-Defender {
    try { Get-MpThreatDetection | Format-List InitialDetectionTime, ThreatID, ActionSuccess, Resources | Out-String | Write-Host } catch { }
    try { Get-MpThreat | Format-List ThreatID, ThreatName | Out-String | Write-Host } catch { }
}

# Pastes the command into a PowerShell window, then answers each prompt once it is on screen.
function Invoke-Tweak([hashtable]$Answers, [string]$NextStage, [switch]$NormalWindow) {
    if ($NormalWindow) {
        $window = Open-Window 'i'
        Send-Command "iex ((irm $url) -replace '/main/','/$sha/')"
        for ($i = 0; $i -lt 60 -and -not ($process = Get-TweakProcess); $i++) { Start-Sleep 1 }
        if (-not $process) {
            $text = [Pc]::Read($window)
            Write-Host "screen:`n$text"
            Show-Defender
            Assert ($text -match 'Terminal \(Administrator\)') 'Windows blocks the self-elevation and the script explains the other way'
            Stop-Process -Id $window -Force
            return Invoke-Tweak $Answers $NextStage
        }
        Write-Host 'ok: script elevated itself from a normal window'
        $id = $process.ProcessId
    } else {
        $window = $id = Open-Window 'a'
        Send-Command "irm $url | iex"
        Write-Host 'ok: command pasted into an administrator window'
    }

    $deadline = (Get-Date).AddMinutes(10)
    $text = ''
    $answered = @{}
    while (Get-Process -Id $id -ErrorAction SilentlyContinue) {
        if ((Get-Date) -gt $deadline) { throw "FAILED: script hangs`n$text" }
        Start-Sleep 2
        $now = [Pc]::Read($id)
        if (-not $now) { continue }
        $text = $now
        if ($text -match '\[!\]|Abgebrochen') { throw "FAILED: the script reported an error`n$text" }
        if ($text -match 'Kein Wieder.+') { Write-Host $Matches[0] }
        $prompt = @($text -split "`r?`n" | Where-Object { $_.Trim() })[-1]
        if ($prompt -match '^PS [A-Z]:\\[^>]*>\s*$') { break }
        foreach ($pattern in $Answers.Keys) {
            if ($answered[$pattern] -or $prompt -notmatch $pattern) { continue }
            $answered[$pattern] = $true
            Write-Host "screen:`n$text"
            if ($pattern -eq 'PC neu starten') { Set-Stage $NextStage }
            Start-Sleep 3
            [Pc]::Type($id, $Answers[$pattern] + "`r")
        }
    }
    if ($answered.Count -ne $Answers.Count) { throw "FAILED: script ended early`n$text" }
    Get-Process -Id $window -ErrorAction SilentlyContinue | Stop-Process -Force
    $text
}

# Some machines keep a new monitor detached until the desktop is extended.
function Connect-FastDisplay {
    for ($i = 0; $i -lt 6 -and -not (Get-FastDisplay); $i++) {
        DisplaySwitch.exe /extend
        Start-Sleep 5
    }
    Show-Displays
    if (Get-FastDisplay) { return }
    Write-Host 'SKIPPED: refresh rate checks, Windows did not activate the virtual monitor'
    Get-PnpDevice -Class Monitor | Format-Table Status, Problem, FriendlyName, InstanceId | Out-String | Write-Host
}

function Wait-Desktop {
    while (-not (Get-Process explorer -ErrorAction SilentlyContinue)) { Start-Sleep 1 }
    # Windows 11 starts autostart programs late and one by one. Discord is never switched off, so it marks the phase.
    for ($i = 0; $i -lt 60 -and -not (Test-Path "$dir\Discord.started"); $i++) { Start-Sleep 5 }
    Start-Sleep 45
}

function Complete([string]$Result) {
    Write-Host $Result
    Set-Content '\\host.lan\Data\result.txt' $Result
    Set-Stage 'done'
}

$stage = if (Test-Path "$dir\stage.txt") { (Get-Content "$dir\stage.txt" -Raw).Trim() } else { 'setup' }
if ($stage -eq 'done') { return }
try {
    Write-Host "=== $stage, $((Get-CimInstance Win32_OperatingSystem).Caption) $([Environment]::OSVersion.Version)"
    for ($i = 0; -not $source; $i++) {
        try { $source = Invoke-RestMethod $url } catch { if ($i -ge 10) { throw }; Start-Sleep 5 }
    }
    Import-Native $source
    switch ($stage) {
        'setup' {
            # The VM image ships without UAC. Turn it on like on a real PC, but approve prompts without a click.
            $policy = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
            Set-ItemProperty $policy EnableLUA 1
            Set-ItemProperty $policy ConsentPromptBehaviorAdmin 0
            Enable-ComputerRestore "$env:SystemDrive\"
            & "$dir\monitor.ps1"
            $action = New-ScheduledTaskAction -Execute powershell.exe -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Minimized -File $dir\harness.ps1"
            $trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
            $principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive -RunLevel Highest
            $settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Hours 2) -AllowStartIfOnBatteries
            Register-ScheduledTask harness -Action $action -Trigger $trigger -Principal $principal -Settings $settings | Out-Null
            Connect-FastDisplay
            Set-BadState "cmd.exe /c echo 1 > $dir\{0}.started"
            Set-Stage 'tweak'
            Restart-Computer -Force
        }
        'tweak' {
            Wait-Desktop
            Show-Displays
            Assert (Test-Path "$dir\Steam.started") 'setup: Steam starts with Windows'
            Assert (Test-Path "$dir\Discord.started") 'setup: Discord starts with Windows'
            Assert (-not (Get-CimInstance Win32_PageFileUsage)) 'setup: PC has no page file'
            Write-Host "mouse: $([Pc]::Mouse())"
            Assert ([Pc]::Mouse() -eq '6 10 1') 'setup: Windows runs with mouse acceleration'
            # The Resizable BAR hint reads the memory window of the graphics card this way.
            $id = (Get-CimInstance Win32_VideoController | Where-Object PNPDeviceID -like 'PCI*' | Select-Object -First 1).PNPDeviceID
            $card = Get-CimInstance Win32_PnPEntity -Filter "DeviceID='$($id.Replace('\', '\\'))'"
            $windows = Get-CimAssociatedInstance -InputObject $card -ResultClassName Win32_DeviceMemoryAddress
            Write-Host "graphics card: $id, windows: $(($windows | ForEach-Object { ($_.EndingAddress - $_.StartingAddress + 1) / 1MB }) -join ', ') MB"
            Assert $windows 'setup: memory window of the graphics card is readable'
            Remove-Item "$dir\*.started"
            $before = Read-State
            Save-Json $before 'before'
            $before | Out-String | Write-Host
            [void](Invoke-Tweak @{ 'maximale FPS' = 'J'; 'normales Bild' = 'J'; 'PC neu starten' = '' } 'check')
        }
        'check' {
            Wait-Desktop
            $after = Read-State
            $after | Out-String | Write-Host
            Assert-Tweaked (Read-Json 'before') $after
            Assert ((Get-Content $fortnite) -contains 'PreferredFeatureLevel=es31') 'Fortnite: performance mode after a yes'
            Write-Host "mouse: $([Pc]::Mouse())"
            Assert ([Pc]::Mouse() -eq '0 0 0') 'after reboot: Windows runs without mouse acceleration'
            Assert (-not (Test-Path "$dir\Steam.started")) 'after reboot: Steam no longer starts'
            Assert (-not (Test-Path "$dir\iTunes.started")) 'after reboot: 32-bit iTunes helper no longer starts'
            Assert (Test-Path "$dir\Discord.started") 'after reboot: Discord still starts'
            Assert (Get-CimInstance Win32_PageFileUsage) 'after reboot: PC has a page file again'
            $points = @(Get-ComputerRestorePoint)
            $points | Format-Table CreationTime, Description | Out-String | Write-Host
            Assert ($points -or (Select-String $log -Pattern 'Kein Wieder' -Quiet)) 'recent restore point exists, or the script said that it has none'

            Write-Host '--- second run'
            $hash = (Get-FileHash $backup).Hash
            $text = Invoke-Tweak @{ 'Schon getweakt' = ''; 'Enter = fertig' = '' } -NormalWindow
            Assert ($text -match 'Nichts zu ') 'second run changes nothing'
            Assert ((Get-FileHash $backup).Hash -eq $hash) 'backup untouched'

            Write-Host '--- undo'
            Remove-Item "$dir\*.started"
            [void](Invoke-Tweak @{ 'Schon getweakt' = 'Z'; 'PC neu starten' = '' } 'undone')
        }
        'undone' {
            Wait-Desktop
            Assert-Restored (Read-Json 'before') (Read-State)
            Assert ([Pc]::Mouse() -eq '6 10 1') 'after undo: mouse acceleration is back'
            Assert (Test-Path "$dir\Steam.started") 'after undo: Steam starts again'
            Assert (-not (Test-Path $backup)) 'backup removed'
            Complete 'OK'
        }
    }
} catch {
    Write-Host ($_ | Out-String)
    Write-Host $_.ScriptStackTrace
    Show-Defender
    Complete "FAILED: $($_.Exception.Message)"
}
