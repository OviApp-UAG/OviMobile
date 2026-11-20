[CmdletBinding()]
param(
    [ValidatePattern('^emulator-[0-9]+$')]
    [string]$Device = 'emulator-5554',
    [ValidateRange(5, 300)]
    [int]$TimeoutSeconds = 45,
    [ValidatePattern('^[0-9a-f]{32}$')]
    [string]$CleanupRun
)

$ErrorActionPreference = 'Stop'
$package = 'com.oviapp.ovimobile.persistence'
$activity = "$package/com.oviapp.ovimobile.MainActivity"
$normalPackage = 'com.oviapp.ovimobile'
$sdk = $env:ANDROID_SDK_ROOT
if (-not $sdk) { $sdk = $env:ANDROID_HOME }
if (-not $sdk) { $sdk = Join-Path $env:LOCALAPPDATA 'Android/Sdk' }
$adb = Join-Path $sdk 'platform-tools/adb.exe'
$repo = Split-Path -Parent $PSScriptRoot
$run = if ($CleanupRun) { $CleanupRun.ToLowerInvariant() } else { [guid]::NewGuid().ToString('N') }

function Invoke-Adb([string[]]$Arguments) {
    $output = & $adb -s $Device @Arguments
    if ($LASTEXITCODE -ne 0) { throw "ADB failed: $($Arguments -join ' ')" }
    return $output
}

function Get-PackagePaths([string]$App) {
    $output = & $adb -s $Device shell pm path --user 0 $App
    $exitCode = $LASTEXITCODE
    $paths = @($output | Where-Object { $_ -match '^package:' } | Sort-Object)
    if ($paths.Count -eq 0 -and $exitCode -in @(0, 1)) { return '' }
    if ($exitCode -ne 0) { throw "Unexpected package path result for $App" }
    return ($paths -join ';')
}

function Get-AppProcess {
    $output = (& $adb -s $Device shell pidof $package | Out-String).Trim()
    if ($LASTEXITCODE -eq 1 -and -not $output) { return $null }
    if ($LASTEXITCODE -ne 0 -or $output -notmatch '^[1-9][0-9]*$') {
        throw 'Expected exactly one process for the harness'
    }
    return [int]$output
}

function Stop-Harness {
    Invoke-Adb @('shell', 'am', 'force-stop', '--user', '0', $package) | Out-Null
    $timer = [Diagnostics.Stopwatch]::StartNew()
    while ($null -ne (Get-AppProcess)) {
        if ($timer.Elapsed.TotalSeconds -ge $TimeoutSeconds) {
            throw 'Harness process survived force-stop'
        }
        Start-Sleep -Milliseconds 200
    }
}

function Start-Harness([string]$Phase) {
    $output = Invoke-Adb @('shell', 'am', 'start', '-W', '--user', '0', '-n', $activity,
        '--es', 'route', "/persistence/$Phase/$run")
    if (-not ($output -match '^Status: ok\s*$') -or ($output -match '^Error')) {
        throw "Android did not start $Phase"
    }
    $processId = Get-AppProcess
    if ($null -eq $processId) { throw "No Android process for $Phase" }
    return $processId
}

function Read-Marker([int]$ProcessId, [string]$Expected) {
    $lines = @(Invoke-Adb @('logcat', '-d', "--pid=$ProcessId", '-v', 'raw', '-s', 'flutter:I') |
        Where-Object { $_ -match '^OVI_PERSISTENCE(?:\s|$)' })
    if ($lines.Count -gt 1) { throw "Duplicate harness markers for PID $ProcessId" }
    if ($lines.Count -eq 0) { return $false }
    $line = $lines[0].Trim()
    $evidence = switch ($Expected) {
        'PREPARED' { ' INTENT_ONLY' }
        'VERIFIED' { ' INTENT_SQLITE SINGLE_OPERATION REPLAY_STABLE CONFLICT SCOPE_ISOLATED' }
        'CLEANED' { '' }
        default { throw "Unknown expected harness marker $Expected" }
    }
    if ($line -ceq "OVI_PERSISTENCE $run $Expected $ProcessId$evidence") { return $true }
    if ($line -cmatch "^OVI_PERSISTENCE $run FAILED $ProcessId ([A-Za-z0-9_-]+)$") {
        throw "Harness reported $($Matches[1]) for $Expected at PID $ProcessId"
    }
    throw "Unexpected harness marker for PID $ProcessId"
}

function Wait-Marker([int]$ProcessId, [string]$Expected) {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    while ($true) {
        if ((Get-AppProcess) -ne $ProcessId) { throw "Process changed before $Expected" }
        if (Read-Marker $ProcessId $Expected) { return }
        if ($timer.Elapsed.TotalSeconds -ge $TimeoutSeconds) {
            throw "Missing $Expected marker for PID $ProcessId"
        }
        Start-Sleep -Milliseconds 200
    }
}

function Confirm-StoppedMarker([int]$ProcessId, [string]$Expected) {
    Stop-Harness
    if (-not (Read-Marker $ProcessId $Expected)) {
        throw "Missing $Expected marker after stopping PID $ProcessId"
    }
}

Push-Location -LiteralPath $repo
try {
    if (-not (Test-Path -LiteralPath $adb)) { throw 'Android platform-tools not found' }
    if ((Invoke-Adb @('get-state')) -ne 'device') { throw "Emulator $Device unavailable" }
    $normalPaths = Get-PackagePaths $normalPackage
    Write-Output "RUN $run device=$Device"

    if ($CleanupRun) {
        if (-not (Get-PackagePaths $package)) { throw 'Isolated package is not installed' }
        Stop-Harness
        $cleanupPid = Start-Harness 'cleanup'
        Wait-Marker $cleanupPid 'CLEANED'
        Confirm-StoppedMarker $cleanupPid 'CLEANED'
        Write-Output "CLEANED $run pid=$cleanupPid"
        return
    }

    $aapt = Get-ChildItem -LiteralPath (Join-Path $sdk 'build-tools') -Filter 'aapt.exe' -Recurse -File |
        Sort-Object FullName -Descending | Select-Object -First 1
    if (-not $aapt) { throw 'Android build-tools aapt.exe not found' }
    & flutter build apk --debug --no-pub -t integration_test/android_persistence_harness.dart --dart-define=OVI_ANDROID_PERSISTENCE_HARNESS=true
    if ($LASTEXITCODE -ne 0) { throw 'Harness APK build failed' }

    $apk = Join-Path $repo 'build/app/outputs/flutter-apk/app-debug.apk'
    $manifest = & $aapt.FullName dump badging $apk
    $packageLine = @($manifest | Where-Object { $_ -match '^package:' })
    if ($LASTEXITCODE -ne 0 -or $packageLine.Count -ne 1 -or
        $packageLine[0] -cnotmatch ('^package: name=''' + [regex]::Escape($package) + ''' ')) {
        throw 'APK is not the isolated persistence package. Installation refused.'
    }
    Write-Output "APK_ID $package"
    $install = Invoke-Adb @('install', '--user', '0', '-t', '-r', $apk)
    if (-not ($install -match '^Success\s*$')) { throw 'APK installation did not report Success' }
    $installedPaths = Get-PackagePaths $package
    if (-not $installedPaths -or (Get-PackagePaths $normalPackage) -ne $normalPaths) {
        throw 'Unexpected Android package state after installation'
    }

    Stop-Harness
    $preparePid = Start-Harness 'prepare'
    Wait-Marker $preparePid 'PREPARED'
    Write-Output "PREPARED $run pid=$preparePid checkpoint=intent-only"
    Confirm-StoppedMarker $preparePid 'PREPARED'
    if ((Get-PackagePaths $package) -ne $installedPaths) { throw 'Package changed between phases' }
    Write-Output "STOPPED pid=$preparePid package-preserved"

    $verifyPid = Start-Harness 'verify'
    if ($verifyPid -eq $preparePid) { throw 'VERIFY did not get a distinct PID' }
    Wait-Marker $verifyPid 'VERIFIED'
    Confirm-StoppedMarker $verifyPid 'VERIFIED'
    if ((Get-PackagePaths $package) -ne $installedPaths -or
        (Get-PackagePaths $normalPackage) -ne $normalPaths) {
        throw 'Unexpected Android package state after verification'
    }
    Write-Output "VERIFIED $run pid=$verifyPid uuid-source=sqlite-intent operations=1 replay=same-uuid conflict=rejected scopes=isolated"
    Write-Output "PASS $run prepare-pid=$preparePid verify-pid=$verifyPid"
} catch {
    throw "FAIL $run. No automatic cleanup. $($_.Exception.Message)"
} finally {
    Pop-Location
}
