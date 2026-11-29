# Usage: .\scripts\build-native.ps1 -Target all -RustProfile debug
param(
    [ValidateSet('android', 'windows', 'all')]
    [string]$Target = 'all',

    [ValidateSet('debug', 'release')]
    [Alias('Profile')]
    [string]$RustProfile = 'debug',

    [string]$OutDir = 'app/android/app/src/main/jniLibs'
)

. "$PSScriptRoot\env.ps1"
$ErrorActionPreference = 'Stop'
$cargoArgs = @('build', '-p', 'driftless-ffi')
if ($RustProfile -eq 'release') {
    $cargoArgs += '--release'
}

Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    if ($Target -in 'windows', 'all') {
        cargo @cargoArgs
        if ($LASTEXITCODE -ne 0) { throw "Windows native build failed ($LASTEXITCODE)" }
    }
    if ($Target -in 'android', 'all') {
        cargo ndk -t arm64-v8a --platform 29 -o $OutDir @cargoArgs
        if ($LASTEXITCODE -ne 0) { throw "Android native build failed ($LASTEXITCODE)" }
    }
} finally {
    Pop-Location
}
