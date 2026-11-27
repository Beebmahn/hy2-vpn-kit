# VPN - Brutal speed: change the download speed the server pushes to this PC (Brutal mode).
# Saves the number into config.yaml and config-ipv6.yaml, then reconnects the profile that is
# connected right now (Windows asks "Yes"). If the VPN is off, the new speed is used next time.
# Phones are not affected: their speed is set in the phone app.
$dir = $PSScriptRoot
$files = 'config.yaml', 'config-ipv6.yaml' | ForEach-Object { Join-Path $dir $_ } | Where-Object { Test-Path $_ }
if (-not $files) { Write-Host 'No config.yaml found next to this script.' -ForegroundColor Red; Start-Sleep 8; exit 1 }

function Get-Down($file) {
    $m = Select-String -Path $file -Pattern '^\s*down:\s*(\d+)\s*mbps' | Select-Object -First 1
    if ($m) { $m.Matches[0].Groups[1].Value } else { '?' }
}

Write-Host 'Brutal download speed (Mbit/s) - the server keeps sending at this rate even when the route drops packets.'
foreach ($f in $files) { Write-Host ("  now {0,4}  in {1}" -f (Get-Down $f), (Split-Path $f -Leaf)) }
Write-Host 'Tip: a little below your real download speed (measured with the VPN off). Too high makes it worse.'
$n = Read-Host 'New speed in Mbit/s (1-1000, or just Enter to cancel)'
if (-not $n) { Write-Host 'Nothing changed.'; Start-Sleep 2; exit 0 }
if ($n -notmatch '^\d+$' -or [int]$n -lt 1 -or [int]$n -gt 1000) {
    Write-Host "'$n' is not a whole number from 1 to 1000. Nothing changed." -ForegroundColor Red; Start-Sleep 6; exit 1
}

$utf8 = New-Object Text.UTF8Encoding($false)
foreach ($f in $files) {
    $t = [IO.File]::ReadAllText($f)
    $new = [regex]::Replace($t, '(?m)^(\s*down:\s*)\d+(\s*mbps)', "`${1}$n`$2")
    if ($new -eq $t -and (Get-Down $f) -ne $n) { Write-Host "No 'down: ... mbps' line in $(Split-Path $f -Leaf) - not changed." -ForegroundColor Yellow; continue }
    [IO.File]::WriteAllText($f, $new, $utf8)
    Write-Host ("  saved {0,4}  in {1}" -f $n, (Split-Path $f -Leaf)) -ForegroundColor Green
}

$active = Join-Path $dir 'active-config.txt'
if ((Get-Process hysteria -ErrorAction SilentlyContinue) -and (Test-Path $active)) {
    $cfg = (Get-Content $active -Raw).Trim()
    Write-Host "Reconnecting ($cfg) so the new speed takes effect - click Yes on the Windows prompt."
    & (Join-Path $dir 'connect.ps1') -Config $cfg
} else {
    Write-Host 'The VPN is not connected: the new speed is used the next time you click Connect.'
    Start-Sleep 5
}
