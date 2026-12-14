# Register the current checkout for APK installs from Windows Explorer.
[CmdletBinding(SupportsShouldProcess)]
param(
    [ValidateRange(0,2147483647)][int]$VmIndex = 1,
    [ValidateNotNullOrEmpty()][string]$MumuInstallDir
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'mumu_common.ps1')

$installation = Resolve-MumuInstallation -MumuInstallDir $MumuInstallDir
$installer = Join-Path $PSScriptRoot 'install_apk.ps1'
$engine = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
foreach ($file in @($engine, $installer)) {
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "File not found: $file" }
}

# Explorer substitutes %1. Invoke PowerShell directly so cmd.exe never parses the APK path.
$command = '"{0}" -NoProfile -ExecutionPolicy Bypass -File "{1}" -MumuInstallDir "{2}" -VmIndex {3} -ApkPath "%1"' -f $engine, $installer, $installation.InstallDir, $VmIndex
$icon = Join-Path $installation.InstallDir 'nx_main\MuMuNxMain.ico'
if (-not (Test-Path -LiteralPath $icon -PathType Leaf)) { $icon = Join-Path $installation.InstallDir 'nx_main\MuMuNxMain.exe' }
if (-not (Test-Path -LiteralPath $icon -PathType Leaf)) { $icon = $installation.CliPath }
$menu = 'HKCU:\Software\Classes\SystemFileAssociations\.apk\Shell\InstallInMuMu'
if ($PSCmdlet.ShouldProcess($menu, "Register $command with icon $icon")) {
    foreach ($key in @($menu, "$menu\command")) {
        if (-not (Test-Path -LiteralPath $key)) { New-Item -Path $key -Force | Out-Null }
    }
    Set-Item -LiteralPath $menu -Value 'Install in MuMu Player (ADB)'
    Set-ItemProperty -LiteralPath $menu -Name Icon -Value ('"{0}",0' -f $icon)
    Set-Item -LiteralPath "$menu\command" -Value $command
    Write-Host "Registered APK installation for VM $VmIndex at $($installation.InstallDir)."
}
