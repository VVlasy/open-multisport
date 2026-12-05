<#
.SYNOPSIS
  Builds the Connect IQ watch app, and optionally sideloads it over USB or
  runs it in the simulator.

.DESCRIPTION
  Finds the newest Connect IQ SDK installed by the SDK Manager (under
  %APPDATA%\Garmin\ConnectIQ\Sdks), the developer key, and a JDK, then runs
  monkeyc. Nothing here is installed for you: see README.md for the three
  one-time steps (SDK Manager, developer key, device files).

.PARAMETER Device
  The product id to build for, as in manifest.xml (default: fenix7).

.PARAMETER Release
  Build a release .prg (optimised, no debug symbols).

.PARAMETER Sideload
  Copy the built .prg into the connected watch's GARMIN\Apps folder. The watch
  must be plugged in over USB and mounted as a drive.

.PARAMETER Simulate
  Start the simulator and run the build in it (monkeydo).

.PARAMETER Package
  Build the store upload (.iq) for every product in the manifest.

.PARAMETER Test
  Build with the (:test) functions under test\ and run them in the simulator
  (monkeydo -t). Fails when any test fails.

.PARAMETER Strict
  Compile with the compiler's strict type check (-l 3). The default build
  checks gradually and lets a wrong cast through to the wrist; strict
  catches it at the desk.
#>
param(
    [string] $Device = "fenix7",
    [switch] $Release,
    [switch] $Sideload,
    [switch] $Simulate,
    [switch] $Package,
    [switch] $Strict,
    [switch] $Test
)

$ErrorActionPreference = "Stop"
$root = $PSScriptRoot

# ── Toolchain ─────────────────────────────────────────────────────────
$sdkRoot = Join-Path $env:APPDATA "Garmin\ConnectIQ\Sdks"
$currentFile = Join-Path $env:APPDATA "Garmin\ConnectIQ\current-sdk.cfg"
if (Test-Path $currentFile) {
    $sdk = (Get-Content $currentFile -Raw).Trim()
} elseif (Test-Path $sdkRoot) {
    $sdk = Get-ChildItem $sdkRoot -Directory | Sort-Object Name -Descending | Select-Object -First 1 -ExpandProperty FullName
}
if (-not $sdk -or -not (Test-Path (Join-Path $sdk "bin\monkeyc.bat"))) {
    throw "No Connect IQ SDK found under $sdkRoot. Install one with the Connect IQ SDK Manager (README.md, step 1)."
}
$monkeyc = Join-Path $sdk "bin\monkeyc.bat"
$monkeydo = Join-Path $sdk "bin\monkeydo.bat"
$simulator = Join-Path $sdk "bin\simulator.exe"
function Start-Simulator {
    if (-not (Get-Process simulator -ErrorAction SilentlyContinue)) {
        Start-Process $simulator
        Start-Sleep -Seconds 8
    }
}

$key = $env:CIQ_DEVELOPER_KEY
if (-not $key) { $key = Join-Path $env:USERPROFILE ".garmin\connectiq\developer_key" }
if (-not (Test-Path $key)) {
    throw "No developer key at $key. Create one (README.md, step 2) or set CIQ_DEVELOPER_KEY."
}

if (-not (Get-Command java -ErrorAction SilentlyContinue)) {
    $jdk = Get-ChildItem "C:\Program Files (x86)\Android\openjdk", "C:\Program Files\Android\jdk", "C:\Program Files\Java", "C:\Program Files\Eclipse Adoptium" -Directory -ErrorAction SilentlyContinue |
        Sort-Object Name -Descending | Select-Object -First 1
    if ($jdk) { $env:PATH = (Join-Path $jdk.FullName "bin") + ";" + $env:PATH }
}
if (-not (Get-Command java -ErrorAction SilentlyContinue)) {
    throw "monkeyc needs a Java runtime on PATH (JDK 11 or newer)."
}

# ── Build ─────────────────────────────────────────────────────────────
$bin = Join-Path $root "bin"
New-Item -ItemType Directory -Force $bin | Out-Null
$jungle = Join-Path $root "monkey.jungle"

if ($Package) {
    $out = Join-Path $bin "OpenMultisport.iq"
    & $monkeyc -e -r -o $out -f $jungle -y $key -w
    if ($LASTEXITCODE -ne 0) { throw "monkeyc failed" }
    Write-Host "Store package: $out"
    return
}

if ($Test) {
    $out = Join-Path $bin "OpenMultisport-$Device-test.prg"
    $flags = @("-d", $Device, "-o", $out, "-f", $jungle, "-y", $key, "-w", "-t")
    if ($Strict) { $flags += @("-l", "3") }
    & $monkeyc @flags
    if ($LASTEXITCODE -ne 0) { throw "monkeyc failed" }
    Start-Simulator
    $results = & $monkeydo $out $Device -t 2>&1 | Tee-Object -FilePath (Join-Path $bin "test-results.txt")
    if ($results -match "FAILED|ERROR") { throw "Tests failed" }
    if (-not ($results -match "PASSED")) { throw "No test results in the simulator output" }
    return
}

$out = Join-Path $bin "OpenMultisport-$Device.prg"
$flags = @("-d", $Device, "-o", $out, "-f", $jungle, "-y", $key, "-w")
if ($Release) { $flags += "-r" }
if ($Strict) { $flags += @("-l", "3") }
& $monkeyc @flags
if ($LASTEXITCODE -ne 0) { throw "monkeyc failed" }
Write-Host "Built: $out"

# ── Deploy ────────────────────────────────────────────────────────────
if ($Sideload) {
    $drive = Get-CimInstance Win32_LogicalDisk | Where-Object { Test-Path (Join-Path $_.DeviceID "GARMIN\Apps") } | Select-Object -First 1
    if (-not $drive) {
        throw "No Garmin watch mounted as a drive (looked for <drive>:\GARMIN\Apps). Plug it in over USB, wake it, and keep the screen on until it mounts."
    }
    $target = Join-Path $drive.DeviceID "GARMIN\Apps\OpenMultisport.prg"
    Copy-Item $out $target -Force
    Write-Host "Sideloaded to $target - unplug the watch and the app appears in the activities / apps list."
}

if ($Simulate) {
    Start-Simulator
    & $monkeydo $out $Device
}
