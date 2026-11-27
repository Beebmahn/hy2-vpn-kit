# VPN - New IPv6: gives the IPv6 backup a fresh address when the old one is blocked.
# The server picks a new random address from its IPv6 network and remakes the IPv6 links and
# QR codes (vpn-new-ipv6). This script then updates config-ipv6.yaml, downloads the new QR
# codes, reconnects if you were on the IPv6 backup, and shows the new QR code to rescan.
# Settings (settings.json next to this script):
#   sshHost            SSH login to the server, e.g. "root@203.0.113.10" (tried first)
#   sshHostV6          the same server over its MAIN IPv6 address (used if IPv4 is blocked)
#   clientFilesRemote  which files to download (default "/root/vpn-clients/*ipv6*")
#   clientDirLocal     where to put them (default: the "clients" folder here)
#   ipv6QrFile         the QR code to show at the end (default "hysteria2-ipv6-qr.png")
$dir = $PSScriptRoot
$s = @{}
$sf = Join-Path $dir 'settings.json'
if (Test-Path $sf) { (Get-Content $sf -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $s[$_.Name] = $_.Value } }
$hosts = @($s['sshHost'], $s['sshHostV6']) | Where-Object { $_ }
if (-not $hosts) { Write-Host 'No sshHost in settings.json (see setup.ps1 -SshHost).' -ForegroundColor Red; Start-Sleep 10; exit 1 }
$remote = if ($s['clientFilesRemote']) { $s['clientFilesRemote'] } else { '/root/vpn-clients/*ipv6*' }
$localDir = if ($s['clientDirLocal']) { $s['clientDirLocal'] } else { Join-Path $dir 'clients' }
$qrFile = if ($s['ipv6QrFile']) { $s['ipv6QrFile'] } else { 'hysteria2-ipv6-qr.png' }
$ssh = "$env:WINDIR\System32\OpenSSH\ssh.exe"; $scp = "$env:WINDIR\System32\OpenSSH\scp.exe"

Write-Host 'This gives your IPv6 backup a NEW address on the server.' -ForegroundColor Yellow
Write-Host 'Old IPv6 QR codes and links stop working; you rescan the new one on your phone.'
if ((Read-Host 'Continue? (y/N)') -notmatch '^(y|yes)$') { Write-Host 'Nothing changed.'; Start-Sleep 2; exit 0 }

$out = $null; $used = $null
foreach ($h in $hosts) {
    Write-Host "Asking the server ($h) for a new IPv6 address..."
    $out = & $ssh -o BatchMode=yes -o ConnectTimeout=15 $h 'vpn-new-ipv6 --json' 2>&1
    if ($LASTEXITCODE -eq 255) { Write-Host "  could not reach $h - trying the next way in" -ForegroundColor Yellow; continue }
    $used = $h; break
}
if (-not $used) { Write-Host 'Could not reach the server at all. Use your provider''s web console.' -ForegroundColor Red; Start-Sleep 10; exit 1 }
$out | Where-Object { $_ -notmatch '^\{' } | ForEach-Object { Write-Host "  $_" }
$json = $out | Where-Object { $_ -match '^\{.*"new"' } | Select-Object -Last 1
if (-not $json) { Write-Host 'The server did not change the address (see above). Nothing else was changed.' -ForegroundColor Red; Start-Sleep 12; exit 1 }
$r = $json | ConvertFrom-Json

$cfg = Join-Path $dir 'config-ipv6.yaml'
if (Test-Path $cfg) {
    $t = [IO.File]::ReadAllText($cfg)
    $t = [regex]::Replace($t, '(?m)^(server:\s*"\[)[0-9a-fA-F:]+(\]:)', "`${1}$($r.new)`$2")
    $t = [regex]::Replace($t, '(?m)^(\s*ipv6Exclude:\s*\[")[0-9a-fA-F:]+(/128"\])', "`${1}$($r.new)`$2")
    [IO.File]::WriteAllText($cfg, $t, (New-Object Text.UTF8Encoding($false)))
    Write-Host "  updated config-ipv6.yaml" -ForegroundColor Green
}

New-Item -ItemType Directory -Force $localDir | Out-Null
# scp needs an IPv6 address in brackets (root@[2001:db8::1]:/path); ssh aliases are used as they are.
$scpHost = if ($used -match '^(?:([^@]+)@)?([0-9a-fA-F]*:[0-9a-fA-F:]+)$') { $(if ($Matches[1]) { "$($Matches[1])@" }) + "[$($Matches[2])]" } else { $used }
& $scp -q -o BatchMode=yes "${scpHost}:$remote" "$localDir\"
if ($LASTEXITCODE -eq 0) { Write-Host "  new QR codes and links saved in $localDir" -ForegroundColor Green }
else { Write-Host "  could not download the new QR codes ($remote)" -ForegroundColor Yellow }

$active = Join-Path $dir 'active-config.txt'
if ((Get-Process hysteria -ErrorAction SilentlyContinue) -and (Test-Path $active) -and ((Get-Content $active -Raw).Trim() -eq 'config-ipv6.yaml')) {
    Write-Host 'You were connected through the IPv6 backup: reconnecting on the new address (click Yes).'
    & (Join-Path $dir 'connect.ps1') -Config 'config-ipv6.yaml'
}

$qr = Join-Path $localDir $qrFile
if (Test-Path $qr) { Write-Host 'Opening the new IPv6 QR code - rescan it in your phone app.'; Start-Process $qr }
Write-Host "Done. New IPv6 backup address: $($r.new)" -ForegroundColor Green
Write-Host 'Delete the downloaded QR codes and links once your devices are updated.'
Start-Sleep 8
