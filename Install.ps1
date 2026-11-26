# Installs or uninstalls Claude Account Switcher for the current Windows user.
# Run Install.cmd or Uninstall.cmd instead of calling this directly.
param([switch]$Uninstall)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms

$AppName   = 'Claude Account Switcher'
$Target    = Join-Path $env:LOCALAPPDATA 'Programs\ClaudeAccountSwitcher'
$DataHome  = Join-Path $env:LOCALAPPDATA 'ClaudeAccountSwitcher'
$StartMenu = Join-Path ([Environment]::GetFolderPath('Programs')) "$AppName.lnk"
$Startup   = Join-Path ([Environment]::GetFolderPath('Startup')) "$AppName.lnk"
$Files     = 'ClaudeAccountSwitcher.ps1', 'ClaudeAccountSwitcher.Core.ps1', 'Start-ClaudeAccountSwitcher.vbs'

function Stop-Switcher {
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
        Where-Object { $_.CommandLine -like '*ClaudeAccountSwitcher.ps1*' } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}

function Show([string]$msg) { [System.Windows.Forms.MessageBox]::Show($msg, $AppName) | Out-Null }

if ($Uninstall) {
    Stop-Switcher
    foreach ($p in $StartMenu, $Startup, $Target) { if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Recurse -Force } }
    $keep = [System.Windows.Forms.MessageBox]::Show(
        "The switcher is removed.`n`nAlso delete your saved Claude accounts and backups? Choose No to keep them for a later reinstall.",
        $AppName, 'YesNo', 'Question')
    if ($keep -eq 'Yes' -and (Test-Path -LiteralPath $DataHome)) { Remove-Item -LiteralPath $DataHome -Recurse -Force }
    Show 'Uninstalled. Claude itself and the account signed in to it are unchanged.'
    exit
}

Stop-Switcher
New-Item -ItemType Directory -Path $Target -Force | Out-Null
foreach ($f in $Files) {
    $src = Join-Path $PSScriptRoot $f
    if (-not (Test-Path -LiteralPath $src)) { Show "Missing file: $f. Extract the whole zip before running Install.cmd."; exit 1 }
    Copy-Item -LiteralPath $src -Destination $Target -Force
}
# Files from a downloaded zip carry a "came from the internet" mark. Clear it on the installed copies.
Get-ChildItem -LiteralPath $Target | Unblock-File

$sh = New-Object -ComObject WScript.Shell
foreach ($lnkPath in @($StartMenu) + @(if (Test-Path -LiteralPath $Startup) { $Startup })) {
    $lnk = $sh.CreateShortcut($lnkPath)
    $lnk.TargetPath = 'wscript.exe'
    $lnk.Arguments = "`"$Target\Start-ClaudeAccountSwitcher.vbs`""
    $lnk.WorkingDirectory = $Target
    $lnk.Description = $AppName
    $lnk.Save()
}

Start-Process wscript.exe -ArgumentList "`"$Target\Start-ClaudeAccountSwitcher.vbs`""
Show "Installed.`n`nThe switcher icon is now in the system tray, next to the clock. If you don't see it, click the ^ arrow there.`n`nRight-click the icon and tick 'Start with Windows' to keep it running after a restart."
