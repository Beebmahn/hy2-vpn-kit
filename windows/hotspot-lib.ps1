# VPN - helpers for Windows Mobile hotspot (dot-sourced by connect/disconnect/hotspot).
# Works through the hotspot's own API (the tethering manager), choosing which connection it
# shares: "hytun" = through the VPN, Wi-Fi = normal internet. The older Internet Connection
# Sharing method is NOT used: on this laptop it fails (0x80040201) and breaks the hotspot.

Add-Type -AssemblyName System.Runtime.WindowsRuntime
$null = [Windows.Networking.Connectivity.NetworkInformation, Windows.Networking.Connectivity, ContentType = WindowsRuntime]
$null = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager, Windows.Networking.NetworkOperators, ContentType = WindowsRuntime]
$script:HotspotAsTask = ([System.WindowsRuntimeSystemExtensions].GetMethods() |
    Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0].
    MakeGenericMethod([Windows.Networking.NetworkOperators.NetworkOperatorTetheringOperationResult])

function Wait-HotspotOperation($op) {
    $task = $script:HotspotAsTask.Invoke($null, @($op))
    if (-not $task.Wait(30000)) { return $null }   # Windows did not answer in 30 s
    return $task.Result
}

function Get-VpnProfile {
    [Windows.Networking.Connectivity.NetworkInformation]::GetConnectionProfiles() | Where-Object ProfileName -eq 'hytun' | Select-Object -First 1
}

function Get-WifiProfile {
    $wifi = Get-NetAdapter -Name 'Wi-Fi' -ErrorAction SilentlyContinue
    if (-not $wifi) { return $null }
    [Windows.Networking.Connectivity.NetworkInformation]::GetConnectionProfiles() | Where-Object {
        try { "{$($_.NetworkAdapter.NetworkAdapterId)}" -eq $wifi.InterfaceGuid -and $_.GetNetworkConnectivityLevel() -eq 'InternetAccess' } catch { $false }
    } | Select-Object -First 1
}

function Test-HotspotOn {
    $p = Get-WifiProfile
    if (-not $p) { $p = Get-VpnProfile }
    if (-not $p) { return $false }
    return ([Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager]::CreateFromConnectionProfile($p).TetheringOperationalState -eq 'On')
}

function Test-HotspotAddress {
    return [bool](Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -like '192.168.137.*' })
}

# (Re)starts the hotspot sharing the given connection profile. Returns $true when the hotspot
# came up with its normal address (192.168.137.1).
function Start-HotspotFrom($profile) {
    if (-not $profile) { return $false }
    $m = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager]::CreateFromConnectionProfile($profile)
    if ($m.TetheringOperationalState -eq 'On') {
        $null = Wait-HotspotOperation $m.StopTetheringAsync()
        Start-Sleep -Seconds 3
    }
    $r = Wait-HotspotOperation $m.StartTetheringAsync()
    if (-not $r -or "$($r.Status)" -ne 'Success') { return $false }
    foreach ($i in 1..20) { if (Test-HotspotAddress) { return $true }; Start-Sleep -Milliseconds 500 }
    return $false
}

# Hotspot through the VPN; falls back to normal Wi-Fi so devices never lose internet.
function Set-HotspotThroughVpn {
    if (Start-HotspotFrom (Get-VpnProfile)) {
        Write-Host 'Hotspot: ON through the VPN (devices show the server address).' -ForegroundColor Green
        return $true
    }
    if (Start-HotspotFrom (Get-WifiProfile)) {
        Write-Host 'Hotspot: could not share through the VPN, so it is ON with the normal internet (no VPN).' -ForegroundColor Yellow
    } else {
        Write-Host 'Hotspot: could not be started. Turn it on in Windows quick settings.' -ForegroundColor Red
    }
    return $false
}
