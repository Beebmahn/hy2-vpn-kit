# hy2-vpn-kit (Hysteria2) - connect this PC in TUN mode.
# Starts Hysteria2 as administrator; its virtual card "hytun" then carries ALL of this PC's
# traffic (no proxy setting needed). If Mobile hotspot is on, it is moved onto the VPN.
# Disconnect VPN.bat undoes everything.
# -Config picks the settings file: config.yaml (normal, IPv4) or config-ipv6.yaml (IPv6 backup).
param([string]$Config = 'config.yaml')
$ErrorActionPreference = 'Stop'
$dir = $PSScriptRoot

$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) {
    # Windows asks "Do you want to allow this app to make changes?" - click Yes.
    # Wait for this window only (not for hysteria.exe it starts, which keeps running).
    $p = Start-Process powershell -Verb RunAs -PassThru -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Config `"$Config`""
    if ($p) { $p.WaitForExit() }
    exit
}

# AHAspeed must not run at the same time: it takes half of all traffic (128.0.0.0/1) and
# switches IPv6 off on the Wi-Fi card while connected, which breaks the IPv6 backup.
$aha = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.InterfaceDescription -like 'TAP-Windows Adapter*' -and $_.Status -eq 'Up' }
if ($aha) {
    Write-Host 'AHAspeed (or another VPN) is connected. Disconnect it and close it from the system tray, then click Connect again.' -ForegroundColor Red
    Start-Sleep 10; exit 1
}
# AHAspeed may have left IPv6 switched off on the Wi-Fi card: switch it back on.
$v6 = Get-NetAdapterBinding -Name 'Wi-Fi' -ComponentID ms_tcpip6 -ErrorAction SilentlyContinue
if ($v6 -and -not $v6.Enabled) {
    Enable-NetAdapterBinding -Name 'Wi-Fi' -ComponentID ms_tcpip6
    Write-Host 'IPv6 was switched off on Wi-Fi (AHAspeed does this); switched it back on.' -ForegroundColor Yellow
    foreach ($i in 1..15) { Start-Sleep 1; if (Get-NetIPAddress -InterfaceAlias 'Wi-Fi' -AddressFamily IPv6 -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -like '2*' }) { break } }
}

$exe = Join-Path $dir 'hysteria.exe'
$log = Join-Path $dir 'hysteria.log'
$backup = Join-Path $dir 'proxy-backup.json'
$reg = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'

# Stop an older copy (for example the proxy-mode one) and start the TUN one.
Get-Process hysteria -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe } | Stop-Process -Force
Start-Sleep -Milliseconds 300
Remove-Item $log -ErrorAction SilentlyContinue
Write-Host "Connecting with $Config ..."
Start-Process -FilePath $exe -ArgumentList 'client', '-c', $Config, '--disable-update-check' `
    -WorkingDirectory $dir -WindowStyle Hidden -RedirectStandardError $log

$ok = $false
foreach ($i in 1..40) {
    Start-Sleep -Milliseconds 500
    $text = Get-Content $log -Raw -ErrorAction SilentlyContinue
    if ($text -match 'FATAL') { break }
    if ($text -match 'connected to server' -and (Get-NetAdapter -Name hytun -ErrorAction SilentlyContinue)) { $ok = $true; break }
}
if (-not $ok) {
    Get-Process hysteria -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe } | Stop-Process -Force
    Write-Host 'Could not connect to the VPN. Details are in hysteria.log.' -ForegroundColor Red
    Start-Sleep 8; exit 1
}

# Name lookups go through the VPN to Cloudflare/Google, not the router's (Chinese) DNS.
Set-DnsClientServerAddress -InterfaceAlias hytun -ServerAddresses 1.1.1.1, 8.8.8.8
Set-NetIPInterface -InterfaceAlias hytun -InterfaceMetric 1

# The proxy setting is not needed in TUN mode: put back what was there before proxy mode.
if (Test-Path $backup) {
    $old = Get-Content $backup -Raw | ConvertFrom-Json
    Set-ItemProperty $reg ProxyEnable ([int]$old.ProxyEnable)
    Remove-Item $backup
}

# Remember which profile is connected (used by the Brutal speed and New IPv6 icons to reconnect it).
Set-Content -Path (Join-Path $dir 'active-config.txt') -Value $Config -Encoding ascii

$ip = & curl.exe -s --max-time 10 --noproxy '*' https://ifconfig.me
Write-Host "Connected to the VPN (all traffic on this PC). Websites now see: $ip" -ForegroundColor Green

# If Mobile hotspot is on, move it onto the VPN (the hytun card is new after every Connect).
. (Join-Path $dir 'hotspot-lib.ps1')
if (Test-HotspotOn) { $null = Set-HotspotThroughVpn }
else { Write-Host 'Hotspot is off. To share the VPN, click "VPN - Hotspot".' }
Start-Sleep 5
