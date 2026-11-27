# hy2-vpn-kit (Hysteria2) - disconnect this PC (TUN mode).
# If Mobile hotspot is on, moves it back to the normal Wi-Fi first (devices keep internet,
# without the VPN). Then stops Hysteria2, which removes the hytun card, and puts back any old
# proxy setting.
$dir = $PSScriptRoot
$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) {
    # Wait for this window only (not for hysteria.exe it starts, which keeps running).
    $p = Start-Process powershell -Verb RunAs -PassThru -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    if ($p) { $p.WaitForExit() }
    exit
}

$exe = Join-Path $dir 'hysteria.exe'
$backup = Join-Path $dir 'proxy-backup.json'
$reg = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'

. (Join-Path $dir 'hotspot-lib.ps1')
$hotspotWasOn = Test-HotspotOn
if ($hotspotWasOn) {
    if (Start-HotspotFrom (Get-WifiProfile)) { Write-Host 'Hotspot: moved back to the normal internet (no VPN).' -ForegroundColor Yellow }
    else { Write-Host 'Hotspot: could not be moved back. Turn it off and on in Windows quick settings.' -ForegroundColor Red }
}

Get-Process hysteria -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe } | Stop-Process -Force
Remove-Item (Join-Path $dir 'active-config.txt') -ErrorAction SilentlyContinue

if (Test-Path $backup) {
    $old = Get-Content $backup -Raw | ConvertFrom-Json
    Set-ItemProperty $reg ProxyEnable ([int]$old.ProxyEnable)
    Remove-Item $backup
}
Write-Host 'Disconnected from the VPN.' -ForegroundColor Yellow
Start-Sleep 5
