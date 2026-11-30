param(
    [switch]$SkipAndroid,
    [switch]$SkipFlutter,
    [switch]$SkipBindings
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
. "$PSScriptRoot\env.ps1"

function Invoke-Check {
    param([string]$Command, [string[]]$Arguments)

    Write-Host "Running $Command $($Arguments -join ' ')"
    & $Command @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "$Command $($Arguments -join ' ') failed (exit $LASTEXITCODE)"
    }
}

function Get-BindingHashes {
    $paths = @('crates/driftless-ffi/src/frb_generated.rs')
    $paths += (Get-ChildItem -LiteralPath 'app/lib/src/rust' -Filter '*.dart' -Recurse -File).FullName
    Get-FileHash -LiteralPath $paths -Algorithm SHA256 | Select-Object Path, Hash
}

Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    Invoke-Check cargo @('fmt', '--all', '--check')
    Invoke-Check cargo @('clippy', '--workspace', '--all-targets', '--', '-D', 'warnings')
    Invoke-Check cargo @('test', '--workspace')

    if (-not $SkipAndroid) {
        Invoke-Check cargo @('ndk', '-t', 'arm64-v8a', 'clippy', '-p', 'driftless-ffi', '-p', 'driftless-platform-android', '--', '-D', 'warnings')
    }

    if (-not $SkipFlutter) {
        Push-Location app
        try {
            Invoke-Check flutter @('analyze')
            Invoke-Check flutter @('test')
        } finally {
            Pop-Location
        }
    }

    if (-not $SkipBindings) {
        $before = @(Get-BindingHashes)
        Invoke-Check flutter_rust_bridge_codegen @('generate')
        $after = @(Get-BindingHashes)
        if (Compare-Object -ReferenceObject $before -DifferenceObject $after -Property Path, Hash) {
            throw 'bindings were stale and have been regenerated'
        }
    }
} finally {
    Pop-Location
}
