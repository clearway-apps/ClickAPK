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
$DefaultRoot = Join-Path $env:LOCALAPPDATA 'Programs\ClickAPK'
$Arp = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\ClickAPK'
$Classes = 'HKCU:\Software\Classes'
$Handlers = @('{C6CD92F4-AC12-4F3F-A760-F400DAC23ED6}', '{856B9881-F122-4B75-9FA2-BC0E272C0CB2}', '{44D590DA-8690-4662-90F1-7233B09A3B92}')
$InfoTip = '{9E9B163B-93AC-4A81-8CF2-77ABA0BBA581}'
$QueryInfo = '{00021500-0000-0000-C000-000000000046}'
$TipPath = "SystemFileAssociations\.apk\shellex\$QueryInfo"
$ExtensionTipPath = ".apk\shellex\$QueryInfo"
$Handlers += $InfoTip
$Keys = @($Arp, "$Classes\Applications\ClickAPK.exe", 'HKCU:\Software\ClickAPK\Capabilities')
$Keys += 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\ClickAndroid'
$Keys += @($Handlers | ForEach-Object { "$Classes\CLSID\$_" })
$Keys += @('apk','apks','xapk' | ForEach-Object { "$Classes\ClickAPK.$_" })
foreach ($key in ($Keys + $DefaultRoot)) {
    if (Test-Path -LiteralPath $key) { throw "Existing ClickAPK install or data found at $key. Use a clean profile." }
}
# Track the desktop shell, not independent Explorer folder processes.
if (!('ClickAPKInstallerShell' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class ClickAPKInstallerShell {
    [DllImport("user32.dll")] static extern IntPtr GetShellWindow();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint processId);
    public static uint GetProcessId() {
        IntPtr window = GetShellWindow();
        if (window == IntPtr.Zero) return 0;
        uint id;
        return GetWindowThreadProcessId(window, out id) == 0 ? 0u : id;
    }
}
'@
}
$shellProcess = [ClickAPKInstallerShell]::GetProcessId()
if (!$shellProcess) { Write-Warning 'No desktop shell found. Skipping Explorer restart checks.' }
function Assert-ShellUnchanged([string]$Pass) {
    if ($shellProcess -and [ClickAPKInstallerShell]::GetProcessId() -ne $shellProcess) {
        throw "Desktop Explorer exited or restarted during silent $Pass."
    }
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
function Invoke-Setup([string]$File, [string]$Arguments = '/S') {
    $p = Start-Process -FilePath $File -ArgumentList $Arguments -Wait -PassThru
    if ($p.ExitCode -ne 0) { throw "Setup returned $($p.ExitCode) from $File" }
}
function Test-InstallCycle([string[]]$Targets) {
    # The installer checks the merged user and machine classes before claiming this slot.
    $originalTips = @{}
    foreach ($path in $TipPath, $ExtensionTipPath) {
        $originalTips[$path] = [string][Microsoft.Win32.Registry]::GetValue("HKEY_CLASSES_ROOT\$path", '', $null)
        if ($originalTips[$path] -eq $InfoTip) { throw 'Existing ClickAPK APK tooltip registration. Use a clean profile.' }
    }
    $occupied = $originalTips[$TipPath] -or $originalTips[$ExtensionTipPath]
    $previous = ''
    $oldRoot = ''
    $uninstaller = $null
    try {
        foreach ($Root in $Targets) {
            $pass = if (!$oldRoot) { 'install' } elseif ($oldRoot -eq $Root) { 'upgrade' } else { 'move' }
            $arguments = '/S'
            $update = $pass -eq 'upgrade' -and $Root -eq $CustomRoot
            if ($update) { $arguments += ' /CLICKAPKUPDATE' }
            if ($pass -ne 'upgrade') {
                if (Test-Path -LiteralPath "$Root\Uninstall.exe") { throw "Unexpected existing uninstaller in $Root" }
                # NSIS requires /D= last and unquoted, even for paths with spaces.
                if ($Root -ne $DefaultRoot -or $oldRoot) { $arguments += " /D=$Root" }
            }
            if ($pass -eq 'move') {
                # Simulate the original fixed-location release, which had no InstallRoot.
                Remove-ItemProperty -LiteralPath $Arp -Name InstallRoot
            }
            $uninstaller = $null
            Invoke-Setup $Installer $arguments
            $entry = Get-ItemProperty -LiteralPath $Arp
            $dir = $entry.InstallLocation
            if ($entry.InstallRoot -ne $Root -or !$dir -or (Split-Path -Parent $dir) -ne $Root -or
                (Split-Path -Leaf $dir) -notlike 'app-*' -or $dir -eq $previous) { throw "Invalid build directory $dir for $Root" }
            if ($entry.UninstallString -ne ('"' + $Root + '\Uninstall.exe"') -or
                $entry.QuietUninstallString -ne ('"' + $Root + '\Uninstall.exe" /S') -or
                !(Test-Path -LiteralPath "$Root\Uninstall.exe" -PathType Leaf)) { throw "Invalid uninstaller in $Root" }
            if ($update -and !(Test-Path -LiteralPath "$previous\ClickAPK.exe" -PathType Leaf)) {
                throw 'Setup retired the previous app before startup was confirmed.'
            }
            foreach ($name in 'ClickAPK.exe','ClickAPK.Updater.exe','ClickAPK.files','ClickAPK.installed','ClickAPK.Inspect.exe','ClickAPK.ico','ClickAPK.Shell.dll') {
                if (!(Test-Path -LiteralPath "$dir\$name" -PathType Leaf)) { throw "Missing installed $name" }
            }
            $uninstaller = "$Root\Uninstall.exe"
            Assert-ShellUnchanged $pass
            if ($pass -eq 'move' -and (Test-Path -LiteralPath "$oldRoot\Uninstall.exe")) { throw 'Old uninstaller still present.' }
            if ($pass -eq 'install' -and $Root -eq $CustomRoot) {
                $nested = "$dir\nested"
                $p = Start-Process -FilePath $Installer -ArgumentList "/S /D=$nested" -Wait -PassThru
                if ($p.ExitCode -ne 7 -or (Test-Path -LiteralPath $nested) -or
                    (Get-ItemPropertyValue -LiteralPath $Arp -Name InstallLocation) -ne $dir) {
                    throw 'Setup did not safely reject a folder inside the active build.'
                }
            }
            foreach ($id in $Handlers) {
                $registered = (Get-Item -LiteralPath "$Classes\CLSID\$id\InprocServer32").GetValue('')
                if ($registered -ne "$dir\ClickAPK.Shell.dll") { throw "Incorrect DLL registration for $id" }
            }
            if ((Get-Item -LiteralPath "$Classes\ClickAPK.apk\shellex\$QueryInfo").GetValue('') -ne $InfoTip) {
                throw "Missing APK tooltip handler on $pass"
            }
            foreach ($path in $originalTips.Keys) {
                $expected = if ($occupied) { $originalTips[$path] } else { $InfoTip }
                if ([string][Microsoft.Win32.Registry]::GetValue("HKEY_CLASSES_ROOT\$path", '', $null) -ne $expected) {
                    throw "Incorrect APK tooltip handler for $path on $pass"
                }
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
            $oldRoot = $Root
            Write-Output "PASS $pass and registered handlers in $Root"
        }
    } finally {
        if ($uninstaller) { Invoke-Setup $uninstaller }
    }
    Assert-ShellUnchanged 'uninstall'
    foreach ($key in $Keys) {
        if (Test-Path -LiteralPath $key) { throw "Stale registration: $key" }
    }
    if (Test-Path -LiteralPath $uninstaller) { throw "Uninstaller not removed: $uninstaller" }
    foreach ($path in $originalTips.Keys) {
        if ([string][Microsoft.Win32.Registry]::GetValue("HKEY_CLASSES_ROOT\$path", '', $null) -ne $originalTips[$path]) {
            throw "Uninstall failed to restore the APK tooltip association for $path"
        }
    }
    if (((Get-AssociationState) -join ';') -ne $original) { throw 'Uninstall changed file defaults' }
    if ([IO.File]::ReadAllText($sentinel) -ne 'keep') { throw 'Unrelated file was modified.' }
    Write-Output 'PASS uninstall, unrelated files and application defaults preserved'
}
$original = (Get-AssociationState) -join ';'
# Keep the script ASCII for Windows PowerShell 5.1 while exercising a Unicode path.
$CustomRoot = Join-Path $env:LOCALAPPDATA ("ClickAPK $([char]0x5b89)$([char]0x88c5) " + [guid]::NewGuid())
$sentinel = "$CustomRoot\app-untouched\keep.txt"
[void][IO.Directory]::CreateDirectory("$CustomRoot\app-untouched")
[IO.File]::WriteAllText($sentinel, 'keep')
$conflict = "$CustomRoot\Uninstall.exe"
[IO.File]::WriteAllText($conflict, 'unrelated')
$p = Start-Process -FilePath $Installer -ArgumentList "/S /D=$CustomRoot" -Wait -PassThru
if ($p.ExitCode -ne 7 -or (Test-Path -LiteralPath $Arp) -or [IO.File]::ReadAllText($conflict) -ne 'unrelated') {
    throw 'Setup did not safely reject the existing uninstaller.'
}
Remove-Item -LiteralPath $conflict
Write-Output 'PASS existing unrelated uninstaller preserved'
Test-InstallCycle @($DefaultRoot, $DefaultRoot)
Test-InstallCycle @($DefaultRoot, $CustomRoot, $CustomRoot)
# Exercise a conflicting provider on a clean profile without overwriting a real one.
$testTip = $null
try {
    if (!(Test-Path -LiteralPath "$Classes\$TipPath") -and
        ![Microsoft.Win32.Registry]::GetValue("HKEY_CLASSES_ROOT\$TipPath", '', $null)) {
        $testTip = [guid]::NewGuid().ToString('B')
        [Microsoft.Win32.Registry]::SetValue("HKEY_CURRENT_USER\Software\Classes\$TipPath", '', $testTip)
    }
    Test-InstallCycle @($CustomRoot, $CustomRoot)
} finally {
    if ($testTip) {
        $key = Get-Item -LiteralPath "$Classes\$TipPath" -ErrorAction SilentlyContinue
        if ($key -and $key.GetValue('') -eq $testTip -and $key.ValueCount -eq 1 -and !$key.SubKeyCount) {
            Remove-Item -LiteralPath "$Classes\$TipPath"
        }
    }
}
Remove-Item -LiteralPath $sentinel
[IO.Directory]::Delete("$CustomRoot\app-untouched")
foreach ($path in $CustomRoot, $DefaultRoot) {
    if (Test-Path -LiteralPath $path) {
        if (Get-ChildItem -LiteralPath $path -Force) { Write-Warning "Check for a DLL still held by Explorer in $path" }
        else { [IO.Directory]::Delete($path) }
    }
}
