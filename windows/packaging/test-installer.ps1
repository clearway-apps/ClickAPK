# For disposable Windows 10/11 x64 test profiles. Opt-in only.
[CmdletBinding()]
param(
    [Parameter(Mandatory=$true, Position=0)][string]$Installer,
    [string]$SmokeExe,
    [switch]$InstallAndRemove
)
$ErrorActionPreference = 'Stop'
if (!$InstallAndRemove) { throw 'This test installs and removes ClickAPK. Use -InstallAndRemove on a clean test profile.' }
if (![Environment]::Is64BitProcess) { throw 'Use 64-bit PowerShell.' }
$Installer = (Resolve-Path -LiteralPath $Installer).Path
$Root = Join-Path $env:LOCALAPPDATA 'Programs\ClickAPK'
$Arp = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\ClickAPK'
$Classes = 'HKCU:\Software\Classes'
$Handlers = @('{C6CD92F4-AC12-4F3F-A760-F400DAC23ED6}', '{856B9881-F122-4B75-9FA2-BC0E272C0CB2}', '{44D590DA-8690-4662-90F1-7233B09A3B92}')
$Keys = @($Arp, $Root, "$Classes\Applications\ClickAPK.exe", 'HKCU:\Software\ClickAPK\Capabilities')
$Keys += 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\ClickAndroid'
$Keys += @($Handlers | ForEach-Object { "$Classes\CLSID\$_" })
$Keys += @('apk','apks','xapk' | ForEach-Object { "$Classes\ClickAPK.$_" })
foreach ($key in $Keys) {
    if (Test-Path -LiteralPath $key) { throw "Existing ClickAPK install or data found at $key. Use a clean profile." }
}
function Get-AssociationState {
    foreach ($ext in 'apk','apks','xapk') {
        $choice = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\.$ext\UserChoice"
        $selected = Get-ItemPropertyValue -LiteralPath $choice -Name ProgId -ErrorAction SilentlyContinue
        $key = Get-Item -LiteralPath "$Classes\.$ext" -ErrorAction SilentlyContinue
        $default = if ($key) { $key.GetValue('') }
        "$ext|$selected|$default"
    }
}
function Invoke-Setup([string]$File) {
    $p = Start-Process -FilePath $File -ArgumentList '/S' -Wait -PassThru
    if ($p.ExitCode -ne 0) { throw "Setup returned $($p.ExitCode) from $File" }
}
$original = (Get-AssociationState) -join ';'
$previous = ''
try {
    foreach ($pass in 'install','upgrade') {
        Invoke-Setup $Installer
        $dir = Get-ItemPropertyValue -LiteralPath $Arp -Name InstallLocation
        if ((Split-Path -Parent $dir) -ne $Root -or !$dir -or $dir -eq $previous) { throw "Invalid build directory $dir" }
        foreach ($name in 'ClickAPK.exe','ClickAPK.installed','ClickAPK.Inspect.exe','ClickAPK.ico','ClickAPK.Shell.dll') {
            if (!(Test-Path -LiteralPath "$dir\$name" -PathType Leaf)) { throw "Missing installed $name" }
        }
        foreach ($id in $Handlers) {
            $registered = (Get-Item -LiteralPath "$Classes\CLSID\$id\InprocServer32").GetValue('')
            if ($registered -ne "$dir\ClickAPK.Shell.dll") { throw "Incorrect DLL registration for $id" }
        }
        foreach ($ext in 'apk','apks','xapk') {
            $command = (Get-Item -LiteralPath "$Classes\ClickAPK.$ext\shell\open\command").GetValue('')
            if ($command -ne ('"' + $dir + '\ClickAPK.exe" "%1"')) { throw "Incorrect open command for $ext" }
        }
        $app = Get-ItemPropertyValue -LiteralPath 'HKCU:\Software\RegisteredApplications' -Name ClickAPK
        if ($app -ne 'Software\ClickAPK\Capabilities') { throw 'Missing app capabilities' }
        if (((Get-AssociationState) -join ';') -ne $original) { throw "Changed file defaults on $pass" }
        & "$PSScriptRoot\test-shell.ps1" -Payload $dir -SmokeExe $SmokeExe -Registered
        $previous = $dir
        Write-Output "PASS $pass and registered handlers"
    }
} finally {
    if (Test-Path -LiteralPath "$Root\Uninstall.exe") { Invoke-Setup "$Root\Uninstall.exe" }
}
foreach ($key in $Keys) {
    if ($key -ne $Root -and (Test-Path -LiteralPath $key)) { throw "Stale registration: $key" }
}
if (((Get-AssociationState) -join ';') -ne $original) { throw 'Uninstall changed file defaults' }
if (Test-Path -LiteralPath $Root) { Write-Warning 'Check for a DLL still held by Explorer before removing the old build directory.' }
Write-Output 'PASS uninstall and application defaults preserved'
