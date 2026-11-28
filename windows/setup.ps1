# VPN - Windows setup.
# Turns the hysteria2:// link from the server installer into a ready-to-use VPN on this PC:
#   1. downloads Hysteria2 and the Wintun driver, and checks their checksums
#   2. writes config.yaml (and config-ipv6.yaml if you give the IPv6 link)
#   3. creates desktop icons: Connect, Disconnect, Hotspot, (Connect IPv6 backup), (Stats)
#
# Usage (in this folder):
#   powershell -ExecutionPolicy Bypass -File setup.ps1
#   powershell -ExecutionPolicy Bypass -File setup.ps1 -Link (Get-Content hysteria2-link.txt) `
#       -Ipv6Link (Get-Content hysteria2-ipv6-link.txt) -Down 10 -SshHost root@203.0.113.10
param(
    [string]$Link,          # hysteria2://... (asked for if left out)
    [string]$Ipv6Link,      # optional: the IPv6 backup link
    [int]$Down = 0,         # Brutal download speed in Mbit/s (0 = take it from the link, else 10)
    [string]$SshHost,       # optional: SSH login to the server, e.g. root@203.0.113.10 (stats page, New IPv6)
    [string]$SshHostV6      # optional: same server over its MAIN IPv6, e.g. root@2001:db8::1 (used if IPv4 is blocked)
)
$ErrorActionPreference = 'Stop'
$dir = $PSScriptRoot
$HysteriaVersion = 'app/v2.13.0'
$HysteriaRepo = 'apernet/hysteria'
$WintunUrl = 'https://www.wintun.net/builds/wintun-0.14.1.zip'
$WintunSha256 = '07c256185d6ee3652e09fa55c0b673e2624b565e02c4b9091c79ca7d2f24ef51'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

function Write-Step($t) { Write-Host "==> $t" -ForegroundColor Magenta }

function ConvertFrom-HysteriaLink([string]$l) {
    $l = $l.Trim()
    $m = [regex]::Match($l, '^hysteria2?://([^@]+)@(\[[0-9a-fA-F:.]+\]|[^:/?#]+):([0-9,\-]+)/?\??([^#]*)(#.*)?$')
    if (-not $m.Success) { throw "That doesn't look like a hysteria2:// link: $($l.Substring(0, [Math]::Min(30, $l.Length)))..." }
    $q = @{}
    foreach ($kv in $m.Groups[4].Value -split '&') {
        if ($kv -match '^([^=]+)=(.*)$') { $q[$Matches[1]] = [Uri]::UnescapeDataString($Matches[2]) }
    }
    [pscustomobject]@{
        Auth = [Uri]::UnescapeDataString($m.Groups[1].Value)
        Host = $m.Groups[2].Value
        Port = $m.Groups[3].Value
        Query = $q
    }
}

function New-ClientConfig($p, [int]$down, [string]$title) {
    $host6 = $p.Host.StartsWith('[')
    $hostOnly = $p.Host.Trim('[', ']')
    $ports = if ($p.Query['mport']) { $p.Query['mport'] } else { $p.Port }
    $server = if ($host6) { "`"[$hostOnly]:$ports`"" } else { "${hostOnly}:$ports" }
    # The server itself must stay outside the tunnel, or the VPN would try to reach itself.
    $ip = $hostOnly
    if (-not ($ip -as [ipaddress])) { $ip = ([System.Net.Dns]::GetHostAddresses($hostOnly) | Select-Object -First 1).IPAddressToString }
    $exclude = if (([ipaddress]$ip).AddressFamily -eq 'InterNetworkV6') { "    ipv6Exclude: [`"$ip/128`"]" } else { "    ipv4Exclude: [$ip/32]" }
    $lines = @(
        "# hy2-vpn-kit (Hysteria2) for this PC - $title. Contains passwords: keep private."
        "# Ports in the range = port hopping; the server forwards them all to Hysteria2."
        "server: $server"
        "auth: $($p.Auth)"
        ""
        "obfs:"
        "  type: $(if ($p.Query['obfs']) { $p.Query['obfs'] } else { 'salamander' })"
        "  salamander:"
        "    password: $($p.Query['obfs-password'])"
        ""
        "tls:"
        "  sni: $(if ($p.Query['sni']) { $p.Query['sni'] } else { 'vpn' })"
        "  insecure: $(if ($p.Query['insecure'] -eq '1') { 'true' } else { 'false' })"
    )
    if ($p.Query['pinSHA256']) { $lines += "  pinSHA256: $($p.Query['pinSHA256'])" }
    $lines += @(
        ""
        "transport:"
        "  udp:"
        "    hopInterval: 30s"
        ""
        "# Brutal mode: the server sends at this speed even when the route drops packets."
        "# Too high makes it worse; start near your real download speed and adjust."
        "bandwidth:"
        "  down: $down mbps"
        ""
        "# Spare proxies on this PC only (for apps that use 127.0.0.1:10809)."
        "socks5:"
        "  listen: 127.0.0.1:10808"
        "http:"
        "  listen: 127.0.0.1:10809"
        ""
        "# TUN mode: a virtual network card `"hytun`" carries ALL of this PC's traffic."
        "tun:"
        "  name: hytun"
        "  mtu: 1400   # not 1500: full-size packets get dropped on the hotspot path"
        "  timeout: 5m"
        "  address:"
        "    ipv4: 100.100.100.101/30"
        "    ipv6: 2001::ffff:ffff:ffff:fff1/126"
        "  route:"
        "    ipv4: [0.0.0.0/0]"
        "    ipv6: [`"2000::/3`"]"
        $exclude
    )
    return ($lines -join "`n") + "`n"
}

function Save-Text($path, $text) { [IO.File]::WriteAllText($path, $text, (New-Object Text.UTF8Encoding($false))) }

# ---------------------------------------------------------------- links -> configs
if (-not $Link) { $Link = Read-Host 'Paste your hysteria2:// link (from hysteria2-link.txt on the server)' }
$main = ConvertFrom-HysteriaLink $Link
if ($Down -le 0) { $Down = if ($main.Query['downmbps'] -as [int]) { [int]$main.Query['downmbps'] } else { 10 } }
Write-Step "writing config.yaml (server $($main.Host), Brutal $Down Mbit/s)"
Save-Text (Join-Path $dir 'config.yaml') (New-ClientConfig $main $Down 'normal')
if ($Ipv6Link) {
    Write-Step 'writing config-ipv6.yaml (IPv6 backup)'
    Save-Text (Join-Path $dir 'config-ipv6.yaml') (New-ClientConfig (ConvertFrom-HysteriaLink $Ipv6Link) $Down 'IPv6 BACKUP')
}
if ($SshHost) {
    $st = [ordered]@{ sshHost = $SshHost }
    if ($SshHostV6) { $st.sshHostV6 = $SshHostV6 }
    Save-Text (Join-Path $dir 'settings.json') (($st | ConvertTo-Json) + "`n")
}

# ---------------------------------------------------------------- downloads (checked)
$tmp = Join-Path $env:TEMP ("vpn-kit-" + [guid]::NewGuid())
New-Item -ItemType Directory $tmp | Out-Null
try {
    if (-not (Test-Path (Join-Path $dir 'hysteria.exe'))) {
        Write-Step "downloading Hysteria2 $($HysteriaVersion.Split('/')[1]) and checking its checksum"
        $base = "https://github.com/$HysteriaRepo/releases/download/$([Uri]::EscapeDataString($HysteriaVersion))"
        Invoke-WebRequest "$base/hysteria-windows-amd64.exe" -OutFile "$tmp\hysteria.exe" -UseBasicParsing
        Invoke-WebRequest "$base/hashes.txt" -OutFile "$tmp\hashes.txt" -UseBasicParsing
        $want = (Select-String -Path "$tmp\hashes.txt" -Pattern '[ /]hysteria-windows-amd64\.exe$').Line -split '\s+' | Select-Object -First 1
        $got = (Get-FileHash "$tmp\hysteria.exe" -Algorithm SHA256).Hash.ToLower()
        if (-not $want -or $want -ne $got) { throw 'Hysteria2 checksum mismatch - not installing.' }
        Copy-Item "$tmp\hysteria.exe" (Join-Path $dir 'hysteria.exe')
    }
    if (-not (Test-Path (Join-Path $dir 'wintun.dll'))) {
        Write-Step 'downloading the Wintun driver and checking its checksum'
        Invoke-WebRequest $WintunUrl -OutFile "$tmp\wintun.zip" -UseBasicParsing
        if ((Get-FileHash "$tmp\wintun.zip" -Algorithm SHA256).Hash.ToLower() -ne $WintunSha256) { throw 'Wintun checksum mismatch - not installing.' }
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $zip = [IO.Compression.ZipFile]::OpenRead("$tmp\wintun.zip")
        try { [IO.Compression.ZipFileExtensions]::ExtractToFile(($zip.Entries | Where-Object FullName -eq 'wintun/bin/amd64/wintun.dll'), (Join-Path $dir 'wintun.dll'), $true) }
        finally { $zip.Dispose() }
    }
} finally { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }

# ---------------------------------------------------------------- desktop icons
Write-Step 'creating desktop icons'
$sh = New-Object -ComObject WScript.Shell
$desk = [Environment]::GetFolderPath('Desktop')
$icons = @(
    @{ n = 'VPN - Connect'; f = 'Connect VPN.bat'; i = 'shell32.dll,18' }
    @{ n = 'VPN - Disconnect'; f = 'Disconnect VPN.bat'; i = 'shell32.dll,27' }
    @{ n = 'VPN - Hotspot'; f = 'Hotspot.bat'; i = 'imageres.dll,25' }
    @{ n = 'VPN - Brutal speed'; f = 'Brutal speed.bat'; i = 'imageres.dll,4' }
)
if ($Ipv6Link) { $icons += @{ n = 'VPN - Connect (IPv6 backup)'; f = 'Connect VPN (IPv6 backup).bat'; i = 'shell32.dll,18' } }
if ($Ipv6Link -and ($SshHost -or (Test-Path (Join-Path $dir 'settings.json')))) { $icons += @{ n = 'VPN - New IPv6'; f = 'New IPv6.bat'; i = 'shell32.dll,238' } }
if ($SshHost -or (Test-Path (Join-Path $dir 'settings.json'))) { $icons += @{ n = 'VPN - Stats'; f = 'Stats.bat'; i = 'imageres.dll,144' } }
foreach ($s in $icons) {
    $l = $sh.CreateShortcut((Join-Path $desk "$($s.n).lnk"))
    $l.TargetPath = Join-Path $dir $s.f
    $l.WorkingDirectory = $dir
    $l.IconLocation = "$env:WINDIR\System32\$($s.i)"
    $l.Save()
    Write-Host "   $($s.n)"
}
Write-Host ''
Write-Host 'Done. Click "VPN - Connect" and answer Yes to the Windows prompt.' -ForegroundColor Green
Write-Host 'Close any other VPN app first (two VPNs at once fight over your traffic).'
