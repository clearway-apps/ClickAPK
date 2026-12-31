# Smoke-test a local copy with no installation arguments. No APK is sent to ADB.
[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$PortableZip)
$ErrorActionPreference = 'Stop'
if (![Environment]::Is64BitProcess) { throw 'Use x64 Windows PowerShell.' }
if (Get-Process -Name ClickAPK,ClickAndroid -ErrorAction SilentlyContinue) {
    throw 'Exit ClickAPK before checking the portable build.'
}
$Temp = Join-Path ([IO.Path]::GetTempPath()) ('ClickAPK Test ' + [guid]::NewGuid())
$Payload = Join-Path $Temp 'ClickAPK'
$ProfileFile = Join-Path $env:LOCALAPPDATA 'ClickAPK\portable.json'
if (Test-Path -LiteralPath $ProfileFile) { throw 'Use a clean test account. Existing portable preferences detected.' }
if (Test-Path -LiteralPath (Join-Path $env:LOCALAPPDATA 'ClickAndroid\portable.json')) {
    throw 'Use a clean test account. Legacy portable preferences detected.'
}
$Start = $null
function Get-ExtensionState {
    foreach ($ext in 'apk','apks','xapk') {
        $k = "HKCU:\Software\Classes\ClickAPK.$ext"
        $a = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\.$ext\UserChoice"
        $value = Get-ItemPropertyValue -LiteralPath $a -Name ProgId -ErrorAction SilentlyContinue
        "$ext|$(Test-Path -LiteralPath $k)|$value"
    }
}
$before = (Get-ExtensionState) -join ';'
try {
    Expand-Archive -LiteralPath (Resolve-Path -LiteralPath $PortableZip).Path -DestinationPath $Temp
    foreach ($name in 'ClickAPK.exe','ClickAPK.Updater.exe','ClickAPK.files','ClickAPK.Inspect.exe','ClickAPK.ico','adb\adb.exe','x64\libSkiaSharp.dll') {
        if (!(Test-Path -LiteralPath "$Payload\$name" -PathType Leaf)) { throw "Missing $name" }
    }
    foreach ($name in 'ClickAPK.Shell.dll','ClickAPK.installed') {
        if (Test-Path -LiteralPath "$Payload\$name") { throw "Unexpected extension $name" }
    }
    $meta = @(& "$Payload\ClickAPK.Inspect.exe" --shell "$PSScriptRoot\..\tests\Packages\Fixtures\fixture.xapk")
    if ($LASTEXITCODE -ne 0 -or $meta[1] -ne 'dev.clickapk.obbfixture') { throw 'XAPK reader failed.' }
    & "$Payload\adb\adb.exe" version
    if ($LASTEXITCODE -ne 0) { throw 'Bundled ADB failed to start.' }
    Add-Type -AssemblyName UIAutomationClient
    foreach ($iconState in 'original','damaged','missing') {
        # Only change the temporary copy. Desktop startup must not depend on Explorer's ICO.
        if ($iconState -eq 'damaged') { [IO.File]::WriteAllText("$Payload\ClickAPK.ico", 'invalid icon') }
        if ($iconState -eq 'missing') { Remove-Item -LiteralPath "$Payload\ClickAPK.ico" }
        $Start = Start-Process -FilePath "$Payload\ClickAPK.exe" -PassThru
        $end = [DateTime]::UtcNow.AddSeconds(20)
        do {
            Start-Sleep -Milliseconds 300
            $Start.Refresh()
            if ($Start.HasExited) { throw "Desktop exited before showing the main window ($iconState icon)." }
        } while (($Start.MainWindowHandle -eq 0 -or $Start.MainWindowTitle -ne 'ClickAPK') -and [DateTime]::UtcNow -lt $end)
        if ($Start.MainWindowHandle -eq 0 -or $Start.MainWindowTitle -ne 'ClickAPK' -or !$Start.Responding) {
            throw "Could not find the ClickAPK desktop window ($iconState icon)."
        }
        # The startup error message box also has the title ClickAPK.
        $window = [System.Windows.Automation.AutomationElement]::FromHandle($Start.MainWindowHandle)
        if ($window.Current.FrameworkId -ne 'WPF') { throw "Expected the WPF main window ($iconState icon)." }
        if ($iconState -eq 'original') {
            $second = Start-Process -FilePath "$Payload\ClickAPK.exe" -PassThru
            if (!$second.WaitForExit(10000) -or $second.ExitCode -ne 0) { throw 'Single instance hand-off failed.' }
        }
        if (!$Start.CloseMainWindow() -or !$Start.WaitForExit(10000) -or $Start.ExitCode -ne 0) {
            throw "Idle main window did not close cleanly ($iconState icon)."
        }
        Write-Output "PASS desktop startup and close with $iconState icon"
    }
    if (((Get-ExtensionState) -join ';') -ne $before) { throw 'File association state changed.' }
    Write-Output 'PASS portable app, XAPK inspection, ADB, IPC, idle close and file associations'
} finally {
    if (!$Start -or $Start.HasExited) {
        if (Test-Path -LiteralPath $Temp) { Remove-Item -LiteralPath $Temp -Recurse -Force }
    } else {
        Write-Warning "Inspect running test app and then remove $Temp"
    }
}
