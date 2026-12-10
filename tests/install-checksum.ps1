param([Parameter(Mandatory)][string]$Bin)

$ErrorActionPreference = 'Stop'
$installer = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $PSScriptRoot '../install.ps1')
$scratch = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))
$oldTemp = $env:TEMP
$oldArchitecture = $env:PROCESSOR_ARCHITECTURE
$env:PROCESSOR_ARCHITECTURE = 'AMD64'
$expectedAsset = "${Bin}_windows_amd64.exe"

# Intercept every download and stop at the installation boundary, before PATH changes or execution.
function Invoke-WebRequest($Uri, $OutFile, [switch]$UseBasicParsing) {
    switch -CaseSensitive ($Uri) {
        "https://github.com/hongmengchen/$Bin/releases/download/v0.1.0/$expectedAsset" {
            Copy-Item -LiteralPath $fixture -Destination $OutFile
        }
        "https://github.com/hongmengchen/$Bin/releases/download/v0.1.0/checksums.txt" {
            Copy-Item -LiteralPath $manifest -Destination $OutFile
            if ($testCase -eq 'missing-file') { throw 'checksum download failed' }
        }
        default { throw "unexpected download: $Uri" }
    }
}

function Get-FileHash($Algorithm, $Path, $LiteralPath) {
    if ($testCase -eq 'no-hasher') {
        throw [System.Management.Automation.CommandNotFoundException]::new('Get-FileHash unavailable')
    }
    if ($testCase -eq 'hash-error') { throw 'checksum calculation failed' }
    if (-not $LiteralPath) { $LiteralPath = $Path }
    Microsoft.PowerShell.Utility\Get-FileHash -Algorithm $Algorithm -LiteralPath $LiteralPath
}

function Move-Item([switch]$Force, $Path, $LiteralPath, $Destination) {
    if (-not $LiteralPath) { $LiteralPath = $Path }
    if ($Destination -eq $expectedTarget -and (Get-Content -Raw -LiteralPath $LiteralPath) -eq 'dummy binary') {
        Set-Content -LiteralPath $moveMarker -Value 'prepared to install'
    }
    throw 'test stopped at the installation boundary'
}

$failures = @()
try {
    New-Item -ItemType Directory -Path $scratch | Out-Null
    $fixture = Join-Path $scratch 'fixture'
    [IO.File]::WriteAllText($fixture, 'dummy binary')
    $digest = (Microsoft.PowerShell.Utility\Get-FileHash -LiteralPath $fixture -Algorithm SHA256).Hash.ToLowerInvariant()
    foreach ($testCase in 'valid', 'valid-binary-mode', 'missing-file', 'missing-entry', 'malformed', 'duplicate', 'no-hasher', 'hash-error', 'mismatch') {
        $dir = Join-Path $scratch $testCase
        $binDir = Join-Path $dir 'bin'
        $env:TEMP = Join-Path $dir 'temp'
        New-Item -ItemType Directory -Force -Path $binDir, $env:TEMP | Out-Null
        $manifest = Join-Path $dir 'checksums.txt'
        $expectedTarget = Join-Path $binDir "$Bin.exe"
        $moveMarker = Join-Path $dir 'move-marker'
        [IO.File]::WriteAllText($expectedTarget, 'previous binary')
        $contents = switch ($testCase) {
            'valid-binary-mode' { "$($digest.ToUpperInvariant()) *$expectedAsset`r`n" }
            'missing-entry' { "$digest  other-file`n" }
            'malformed' { "$digest  $expectedAsset extra-field`n" }
            'duplicate' { "$digest  $expectedAsset`n$digest  $expectedAsset`n" }
            'mismatch' { "$('0' * 64)  $expectedAsset`n" }
            default { "$digest  $expectedAsset`n" }
        }
        [IO.File]::WriteAllText($manifest, $contents)

        # Run from a script file so the installer's exit is scoped to that invocation.
        $scriptPath = Join-Path $dir 'install.ps1'
        [IO.File]::WriteAllText($scriptPath, $installer, [Text.UTF8Encoding]::new($true))
        $global:LASTEXITCODE = 0
        $output = & $scriptPath -Version v0.1.0 -BinDir $binDir 6>&1
        $status = $global:LASTEXITCODE
        $shouldMove = $testCase -in 'valid', 'valid-binary-mode'
        if ($status -ne 1 -or (Test-Path -LiteralPath $moveMarker) -ne $shouldMove -or
            @(Get-ChildItem -Force -LiteralPath $env:TEMP).Count -ne 0 -or
            (Get-Content -Raw -LiteralPath $expectedTarget) -ne 'previous binary') {
            $failures += "$Bin / $testCase (exit $status): $output"
        }
    }
} finally {
    $env:TEMP = $oldTemp
    $env:PROCESSOR_ARCHITECTURE = $oldArchitecture
    Remove-Item -Recurse -Force -LiteralPath $scratch -ErrorAction SilentlyContinue
}
if ($failures.Count) { throw ($failures -join "`n") }
exit 0
