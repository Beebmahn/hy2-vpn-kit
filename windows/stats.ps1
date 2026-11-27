# Happie VPN Stats - opens the analytics page.
# The page only listens on the server's private address, so this opens a secure SSH
# link (localhost:8088 -> server's 127.0.0.1:8088) and then opens the page in the browser.
# The SSH login to use comes from settings.json ("sshHost"), for example "root@203.0.113.10"
# or an alias from your ~/.ssh/config. It must log in with a key (no password prompt).
$port = 8088
$settingsFile = Join-Path $PSScriptRoot 'settings.json'
$sshHost = $null
if (Test-Path $settingsFile) { $sshHost = (Get-Content $settingsFile -Raw | ConvertFrom-Json).sshHost }
if (-not $sshHost) {
    Write-Host 'No SSH login set. Run setup.ps1 with -SshHost root@YOUR_SERVER_IP, or put {"sshHost": "root@YOUR_SERVER_IP"} in settings.json.' -ForegroundColor Red
    Start-Sleep 10; exit 1
}
function Test-Port { try { $c = New-Object Net.Sockets.TcpClient; $c.Connect('127.0.0.1', $port); $c.Close(); $true } catch { $false } }

if (-not (Test-Port)) {
    Start-Process -FilePath "$env:WINDIR\System32\OpenSSH\ssh.exe" -WindowStyle Hidden -ArgumentList @(
        '-N', '-L', "${port}:127.0.0.1:${port}",
        '-o', 'ExitOnForwardFailure=yes', '-o', 'ServerAliveInterval=30', '-o', 'BatchMode=yes',
        $sshHost)
    foreach ($i in 1..20) { Start-Sleep -Milliseconds 500; if (Test-Port) { break } }
}
if (Test-Port) {
    Start-Process "http://localhost:$port/"
} else {
    Write-Host "Could not open the secure link to $sshHost. Check that 'ssh $sshHost' logs in without a password." -ForegroundColor Red
    Start-Sleep 8
}
