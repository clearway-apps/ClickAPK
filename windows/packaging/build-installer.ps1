[CmdletBinding()]
param(
    [Parameter(Mandatory=$true, Position=0)][string]$Stage,
    [Parameter(Mandatory=$true, Position=1)][string]$Output,
    [Parameter(Position=2)][ValidatePattern('^\d+\.\d+\.\d+$')][string]$Version = '1.3.0',
    [string]$MSBuild = 'msbuild.exe',
    [string]$MakeNSIS = 'makensis.exe'
)
$ErrorActionPreference = 'Stop'
$Stage = (Resolve-Path -LiteralPath $Stage).Path
$Output = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Output)
if ($Output.StartsWith($Stage.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Output must be outside the portable stage.'
}
foreach ($file in 'ClickAPK.exe','ClickAPK.Updater.exe','ClickAPK.files','ClickAPK.Inspect.exe','ClickAPK.ico') {
    if (!(Test-Path -LiteralPath (Join-Path $Stage $file) -PathType Leaf)) { throw "Missing $file" }
}
foreach ($file in 'ClickAPK.Shell.dll','ClickAPK.installed') {
    if (Test-Path -LiteralPath (Join-Path $Stage $file)) { throw "Installer-only file in portable stage: $file" }
}
$Shell = Join-Path $PSScriptRoot '..\src\Shell'
& $MSBuild "$Shell\ClickAPK.Shell.vcxproj" /nologo /m /p:Configuration=Release /p:Platform=x64
if ($LASTEXITCODE -ne 0) { throw 'Native shell build failed' }
$Dll = (Resolve-Path -LiteralPath "$Shell\bin\Release\ClickAPK.Shell.dll").Path
[void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $Output))
if ($MakeNSIS -eq 'makensis.exe' -and !(Get-Command $MakeNSIS -ErrorAction SilentlyContinue)) {
    $MakeNSIS = Join-Path ${env:ProgramFiles(x86)} 'NSIS\makensis.exe'
}
& $MakeNSIS /V3 /INPUTCHARSET UTF8 "/DSTAGE=$Stage" "/DOUTPUT=$Output" "/DVER=$Version" "/DSHELL_DLL=$Dll" "$PSScriptRoot\ClickAPK.nsi"
if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $Output -PathType Leaf)) { throw 'NSIS packaging failed' }
