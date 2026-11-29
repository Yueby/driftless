param(
    [Parameter(Mandatory)]
    [ValidateSet('windows', 'android')]
    [string]$Target,

    [switch]$Release,
    [string]$Device,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\env.ps1"

$projectRoot = Split-Path -Parent $PSScriptRoot
$rustProfile = 'debug'
$flutterArgs = @('run')
if ($Release) {
    $rustProfile = 'release'
    $flutterArgs += '--release'
}

if ($Target -eq 'windows') {
    $Device = 'windows'
} elseif (-not $Device) {
    $devices = @(adb devices)
    if ($LASTEXITCODE -ne 0) { throw "adb devices failed (exit $LASTEXITCODE)" }
    $devices | Write-Host
    $readyDevices = @($devices | ForEach-Object {
        if ($_ -match '^(\S+)\s+device\s*$') { $Matches[1] }
    })

    if ($readyDevices.Count -gt 1) {
        # Prefer USB first and collapse duplicate connections using the hardware serial.
        $uniqueDevices = @{}
        foreach ($deviceId in ($readyDevices | Sort-Object { $_ -match ':\d+$|\._adb.*\._tcp\.?$' })) {
            $serial = (adb -s $deviceId shell getprop ro.serialno 2>$null) -join ''
            $serial = $serial.Trim()
            if ($LASTEXITCODE -ne 0 -or -not $serial -or $serial -eq 'unknown') {
                $serial = $deviceId
            }
            if (-not $uniqueDevices.ContainsKey($serial)) {
                $uniqueDevices[$serial] = $deviceId
            }
        }
        $readyDevices = @($uniqueDevices.Values)
    }

    if ($readyDevices.Count -ne 1) {
        throw "Found $($readyDevices.Count) available Android devices. Pass -Device <id> from adb devices."
    }
    $Device = $readyDevices[0]
}
$flutterArgs += @('-d', $Device)

$nativeScript = Join-Path $PSScriptRoot 'build-native.ps1'
$appDir = Join-Path $projectRoot 'app'
$windowsTargetDir = Join-Path $projectRoot 'target'
if ($DryRun) {
    if ($Target -eq 'windows') {
        Write-Host "CARGO_TARGET_DIR='$windowsTargetDir' for native build"
    }
    Write-Host "& '$nativeScript' -Target $Target -RustProfile $rustProfile"
    Write-Host "Set-Location '$appDir'"
    Write-Host "flutter $($flutterArgs -join ' ')"
    return
}

$previousTargetDir = $env:CARGO_TARGET_DIR
try {
    if ($Target -eq 'windows') {
        # The Windows runner reads the DLL from the workspace's target directory.
        $env:CARGO_TARGET_DIR = $windowsTargetDir
    }
    & $nativeScript -Target $Target -RustProfile $rustProfile
} finally {
    $env:CARGO_TARGET_DIR = $previousTargetDir
}

Push-Location $appDir
try {
    flutter @flutterArgs
    if ($LASTEXITCODE -ne 0) { throw "flutter run failed (exit $LASTEXITCODE)" }
} finally {
    Pop-Location
}
