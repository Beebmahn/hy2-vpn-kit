# Happie VPN - turn on Mobile hotspot THROUGH the VPN in one click.
# Connects the VPN first if needed (Windows asks "Yes" for that), then starts the hotspot
# sharing the VPN card "hytun". Falls back to the normal Wi-Fi if that fails.
$dir = $PSScriptRoot
if (-not (Get-NetAdapter -Name hytun -ErrorAction SilentlyContinue | Where-Object Status -eq 'Up')) {
    Write-Host 'Connecting the VPN first...'
    & (Join-Path $dir 'connect.ps1')
    if (-not (Get-NetAdapter -Name hytun -ErrorAction SilentlyContinue | Where-Object Status -eq 'Up')) {
        Write-Host 'The VPN did not connect, so the hotspot was not changed.' -ForegroundColor Red
        Start-Sleep 8; exit 1
    }
}
. (Join-Path $dir 'hotspot-lib.ps1')
$null = Set-HotspotThroughVpn
Write-Host 'Tip: turn off mobile data on hotspot devices, or they may skip the hotspot.'
Start-Sleep 6
