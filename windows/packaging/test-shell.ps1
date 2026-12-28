[CmdletBinding()]
param(
    [Parameter(Mandatory=$true, Position=0)][string]$Payload,
    [string]$SmokeExe,
    [string]$FixtureDirectory = (Join-Path $PSScriptRoot '..\tests\Packages\Fixtures'),
    [switch]$Registered
)
$ErrorActionPreference = 'Stop'
if (-not [Environment]::Is64BitProcess) { throw 'Run from 64-bit PowerShell.' }
$Payload = (Resolve-Path -LiteralPath $Payload).Path
$Dll = (Resolve-Path -LiteralPath "$Payload\ClickAPK.Shell.dll").Path
$Worker = (Resolve-Path -LiteralPath "$Payload\ClickAPK.Inspect.exe").Path
$Temp = Join-Path ([IO.Path]::GetTempPath()) ("ClickAPK-Smoke-" + [guid]::NewGuid())
[void][IO.Directory]::CreateDirectory($Temp)
try {
    if (!$SmokeExe) {
        $SmokeExe = "$Temp\ShellSmoke.exe"
        $source = Join-Path $PSScriptRoot '..\src\Shell\tests\Smoke.cpp'
        Push-Location $Temp
        try {
            & cl.exe /nologo /EHsc /std:c++17 /utf-8 /O2 /MT /DUNICODE /D_UNICODE $source "/Fe:$SmokeExe" /link /MACHINE:X64 Shlwapi.lib Ole32.lib Uuid.lib Shell32.lib Gdi32.lib User32.lib
            if ($LASTEXITCODE -ne 0) { throw 'Cannot build the native test host.' }
        } finally { Pop-Location }
    }
    $SmokeExe = (Resolve-Path -LiteralPath $SmokeExe).Path
    $target = if ($Registered) { '--registered' } else { $Dll }
    foreach ($extension in 'apk','apks') {
        $fixture = Join-Path $Temp ("case number 1." + $extension)
        Copy-Item -LiteralPath (Join-Path $FixtureDirectory "fixture.$extension") -Destination $fixture
        $metadata = @(& $Worker --shell $fixture)
        if ($LASTEXITCODE -ne 0 -or $metadata.Count -ne 7 -or
            $metadata[1] -ne 'dev.clickapk.fixture' -or $metadata[2] -ne '4.2.0' -or
            $metadata[3] -ne '42' -or $metadata[4] -ne '26' -or $metadata[5] -ne '35' -or
            !$metadata[6].StartsWith('iVBORw0KGgo')) { throw "Invalid inspector output for $extension" }
        & $SmokeExe $target $fixture
        if ($LASTEXITCODE -ne 0) { throw "Native handler smoke test failed for $fixture" }
    }
    $xapk = Join-Path $FixtureDirectory 'fixture.xapk'
    if (Test-Path -LiteralPath $xapk) {
        $metadata = @(& $Worker --shell (Resolve-Path -LiteralPath $xapk).Path)
        if ($LASTEXITCODE -ne 0 -or $metadata[1] -ne 'dev.clickapk.obbfixture' -or
            $metadata[3] -ne '42') { throw 'Invalid inspector output for XAPK' }
        Write-Output 'PASS XAPK metadata without an embedded icon'
    }
    $invalid = Join-Path $Temp 'invalid.apk'
    [IO.File]::WriteAllText($invalid, 'malformed')
    & $Worker --shell $invalid
    if ($LASTEXITCODE -eq 0) { throw 'Worker accepted malformed input.' }
    Write-Output 'PASS malformed input rejected'
} finally {
    Remove-Item -LiteralPath $Temp -Recurse -Force
}
