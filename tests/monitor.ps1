# Adds a virtual 1920x1080 monitor with 60, 144 and 240 Hz. Throwaway x64 test machines only.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$dir = 'C:\VirtualDisplayDriver'
New-Item $dir -ItemType Directory -Force | Out-Null

function Expand-Pinned([string]$Url, [string]$Sha256) {
    $zip = "$dir\$(Split-Path $Url -Leaf)"
    Invoke-WebRequest $Url -OutFile $zip -UseBasicParsing
    if ((Get-FileHash $zip).Hash -ne $Sha256) { throw "Checksum mismatch: $Url" }
    Expand-Archive $zip "$zip.d" -Force
}

Expand-Pinned 'https://github.com/VirtualDrivers/Virtual-Display-Driver/releases/download/26.12.3/VirtualDisplayDriver-x64.Driver.Only.zip' `
    '9238068c6288e05445381e7bfb111d71e1a554d44f5f9293d5156d181c83c066'
Expand-Pinned 'https://github.com/nefarius/nefcon/releases/download/v1.21.1/nefcon_v1.21.1.zip' `
    '28292f4b1417484db6ad23c47ffc18ea99d3de3bdb3bbbe60c8ed11703a3780a'

@'
<?xml version='1.0' encoding='utf-8'?>
<vdd_settings>
    <monitors><count>1</count></monitors>
    <gpu><friendlyname>default</friendlyname></gpu>
    <global>
        <g_refresh_rate>60</g_refresh_rate>
        <g_refresh_rate>144</g_refresh_rate>
        <g_refresh_rate>240</g_refresh_rate>
    </global>
    <resolutions>
        <resolution><width>1920</width><height>1080</height><refresh_rate>60</refresh_rate></resolution>
    </resolutions>
</vdd_settings>
'@ | Set-Content "$dir\vdd_settings.xml" -Encoding UTF8

$inf = (Get-ChildItem $dir -Recurse -Filter MttVDD.inf | Select-Object -First 1).FullName
$certificates = New-Object Security.Cryptography.X509Certificates.X509Certificate2Collection
$certificates.Import([IO.File]::ReadAllBytes((Get-ChildItem (Split-Path $inf) -Filter *.cat | Select-Object -First 1).FullName))
$store = New-Object Security.Cryptography.X509Certificates.X509Store 'TrustedPublisher', 'LocalMachine'
$store.Open('ReadWrite')
foreach ($certificate in $certificates) { $store.Add($certificate) }
$store.Close()

$nefcon = (Get-ChildItem $dir -Recurse -Filter nefconc.exe | Where-Object FullName -match 'x64' | Select-Object -First 1).FullName
& $nefcon install $inf 'Root\MttVDD'
Write-Host "nefcon exit code $LASTEXITCODE"
Start-Sleep -Seconds 5
# Some machines keep a new monitor detached until the desktop is extended.
DisplaySwitch.exe /extend
Start-Sleep -Seconds 5
Get-PnpDevice -Class Display | Format-Table Status, FriendlyName, InstanceId | Out-String | Write-Host
