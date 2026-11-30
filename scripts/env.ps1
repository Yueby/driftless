# Dot-source this script to load Driftless D:\Develop toolchains without polluting C:\
# Usage: . .\scripts\env.ps1

# GitHub Actions runners bring their own toolchains; the D:\Develop layout below is local only.
if ($env:GITHUB_ACTIONS) { return }

$env:CARGO_HOME = "D:\Develop\Rust\.cargo"
$env:RUSTUP_HOME = "D:\Develop\Rust\.rustup"
$env:ANDROID_HOME = "D:\Develop\Android\Sdk"
$env:ANDROID_SDK_ROOT = "D:\Develop\Android\Sdk"
$env:ANDROID_USER_HOME = "D:\Develop\Android\.android"
$env:ANDROID_NDK_HOME = "D:\Develop\Android\Sdk\ndk\28.2.13676358"
$env:PUB_CACHE = "D:\Develop\Flutter\pub-cache"
$env:GRADLE_USER_HOME = "D:\Develop\Gradle"
$env:JAVA_HOME = "C:\Program Files\Microsoft\jdk-17.0.18.8-hotspot"
$driftlessTemp = "D:\Temp"
if (-not (Test-Path -LiteralPath $driftlessTemp -PathType Container)) {
    New-Item -Path $driftlessTemp -ItemType Directory -Force -ErrorAction Stop | Out-Null
}
$env:TEMP = $driftlessTemp
$env:TMP = $driftlessTemp
$env:CMAKE_GENERATOR = "Ninja"

# cl.exe can already be on PATH without the matching INCLUDE/LIB (cc-rs then trusts it and the
# C compile fails), so key off INCLUDE rather than cl.exe.
if (-not $env:INCLUDE -or -not $env:LIB) {
    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    if (Test-Path -LiteralPath $vswhere) {
        $vsInstall = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
        if ($vsInstall) {
            $vsInstaller = Split-Path -Parent $vswhere
            if (($env:Path -split ';') -notcontains $vsInstaller) {
                $env:Path = "$env:Path;$vsInstaller"
            }
            $vcvars = Join-Path $vsInstall 'VC\Auxiliary\Build\vcvars64.bat'
            $vsEnvironment = cmd.exe /d /c "`"$vcvars`" >nul && set"
            if ($LASTEXITCODE -ne 0) {
                throw "vcvars64.bat failed (exit $LASTEXITCODE)"
            }
            foreach ($entry in $vsEnvironment) {
                if ($entry -match '^([^=]+)=(.*)$') {
                    [Environment]::SetEnvironmentVariable($Matches[1], $Matches[2], 'Process')
                }
            }
        }
    }
}

$prependPaths = @(
    "D:\Develop\Rust\.cargo\bin",
    "D:\Develop\Flutter\flutter\bin",
    "C:\Program Files\Microsoft\jdk-17.0.18.8-hotspot\bin",
    "D:\Develop\Android\Sdk\platform-tools",
    "D:\Develop\Android\Sdk\ndk\28.2.13676358\toolchains\llvm\prebuilt\windows-x86_64\bin"
)

for ($i = $prependPaths.Count - 1; $i -ge 0; $i--) {
    $p = $prependPaths[$i]
    if ((Test-Path -LiteralPath $p) -and (($env:Path -split ';') -notcontains $p)) {
        $env:Path = "$p;$env:Path"
    }
}
