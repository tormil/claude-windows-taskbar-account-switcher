# Claude Account Switcher for Windows
# A system tray icon that switches the Claude desktop app between accounts.
# https://github.com/tormil/claude-windows-taskbar-account-switcher
#
# Right-click (or left-click) the icon in the taskbar's system tray, next to the clock.

param()

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing, Microsoft.VisualBasic
. (Join-Path $PSScriptRoot 'ClaudeAccountSwitcher.Core.ps1')

$AppName    = 'Claude Account Switcher'
$AppVersion = '1.0.0'
$RepoUrl    = 'https://github.com/tormil/claude-windows-taskbar-account-switcher'

# Where Claude keeps its data, and where the switcher keeps saved accounts.
# Both can be overridden for testing.
$DataDir  = if ($env:CLAUDE_SWITCHER_DATA) { $env:CLAUDE_SWITCHER_DATA } else { Join-Path $env:APPDATA 'Claude' }
$AppHome  = if ($env:CLAUDE_SWITCHER_HOME) { $env:CLAUDE_SWITCHER_HOME } else { Join-Path $env:LOCALAPPDATA 'ClaudeAccountSwitcher' }
New-Item -ItemType Directory -Path $AppHome -Force | Out-Null
$LogFile  = Join-Path $AppHome 'switcher.log'
$Startup  = Join-Path ([Environment]::GetFolderPath('Startup')) "$AppName.lnk"
$Launcher = Join-Path $PSScriptRoot 'Start-ClaudeAccountSwitcher.vbs'

# One running copy per data folder.
$hash = [BitConverter]::ToString((New-Object Security.Cryptography.SHA1Managed).ComputeHash([Text.Encoding]::UTF8.GetBytes($AppHome.ToLowerInvariant()))).Replace('-', '').Substring(0, 12)
$created = $false
$mutex = New-Object System.Threading.Mutex($true, "Local\ClaudeAccountSwitcher-$hash", [ref]$created)
if (-not $created) { exit }

function Write-Log([string]$msg) {
    try {
        if ((Test-Path -LiteralPath $LogFile) -and (Get-Item -LiteralPath $LogFile).Length -gt 512KB) {
            Move-Item -LiteralPath $LogFile -Destination "$LogFile.old" -Force
        }
        Add-Content -LiteralPath $LogFile -Value "$(Get-Date -Format s)  $msg"
    } catch {}
}

# Saved accounts used to live next to the script (early versions). Move them once.
foreach ($item in 'accounts.json', 'accounts', 'backups') {
    $old = Join-Path $PSScriptRoot $item
    $new = Join-Path $AppHome $item
    if ((Test-Path -LiteralPath $old) -and -not (Test-Path -LiteralPath $new)) {
        Move-Item -LiteralPath $old -Destination $new
        Write-Log "Moved $item from $PSScriptRoot"
    }
}

function Show-Error([string]$msg) {
    Write-Log "ERROR: $msg"
    [System.Windows.Forms.MessageBox]::Show($msg, $AppName, 'OK', 'Error') | Out-Null
}

function Confirm-Box([string]$msg) {
    ([System.Windows.Forms.MessageBox]::Show($msg, $AppName, 'OKCancel', 'Question')) -eq 'OK'
}

function Ask-Name([string]$prompt, [string]$default) {
    $n = [Microsoft.VisualBasic.Interaction]::InputBox($prompt, $AppName, $default)
    if ([string]::IsNullOrWhiteSpace($n)) { return $null }
    return $n.Trim()
}

function Get-ActiveAccount {
    $uuid = Get-LiveAccountUuid $DataDir
    if (-not $uuid) { return $null }
    Get-Accounts $AppHome | Where-Object { $_.uuid -eq $uuid } | Select-Object -First 1
}

function Notify([string]$text) {
    $tray.BalloonTipTitle = $AppName
    $tray.BalloonTipText = $text
    $tray.ShowBalloonTip(3000)
}

function Assert-ClaudeInstalled {
    if (-not (Test-ClaudeDesktopInstalled $DataDir)) {
        throw "The Claude desktop app's data folder wasn't found at $DataDir. Install Claude from claude.ai/download and sign in once."
    }
}

# Saves whatever account is signed in right now (refreshing its saved copy).
# Returns $false if the user cancelled naming a new account.
function Save-CurrentBeforeLeaving {
    if (-not (Test-LiveSignedIn $DataDir)) { return $true }
    if (Get-ActiveAccount) { [void](Save-LiveAsAccount $DataDir $AppHome $null); return $true }
    $n = @(Get-Accounts $AppHome).Count + 1
    $name = Ask-Name "The account signed in right now isn't saved yet.`nGive it a name (for example its email) so you can switch back to it:" "Account $n"
    if (-not $name) { return $false }
    [void](Save-LiveAsAccount $DataDir $AppHome $name)
    return $true
}

function Invoke-Switch($target) {
    if (-not (Confirm-Box "Switch Claude to '$($target.name)'?`n`nClaude will close and reopen. Anything running in it, such as a reply being written or a Code task, will stop.")) { return }
    try {
        Assert-ClaudeInstalled
        Notify "Switching to $($target.name)..."
        Stop-ClaudeDesktop $DataDir
        Save-SafetyBackup $DataDir $AppHome
        if (-not (Save-CurrentBeforeLeaving)) { Start-ClaudeDesktop; return }
        Restore-AuthSnapshot $DataDir (Get-SnapDir $AppHome $target.id)
        Write-Log "Switched to $($target.name)"
        Start-ClaudeDesktop
        Update-Tooltip
    } catch { Show-Error "Switching failed: $($_.Exception.Message)"; try { Start-ClaudeDesktop } catch {} }
}

function Invoke-AddAccount {
    $msg = "Add another account:`n`n1. Claude closes, and the account signed in now is saved.`n2. Claude reopens on the sign-in screen.`n3. Sign in with the other account.`n`nDon't use Log out inside Claude. It can make the saved login stop working. Continue?"
    if (-not (Confirm-Box $msg)) { return }
    try {
        Assert-ClaudeInstalled
        Stop-ClaudeDesktop $DataDir
        Save-SafetyBackup $DataDir $AppHome
        if (-not (Save-CurrentBeforeLeaving)) { Start-ClaudeDesktop; return }
        Clear-LiveAuth $DataDir
        Write-Log 'Cleared sign-in for adding an account'
        Start-ClaudeDesktop
        Notify 'Sign in with the other account. The switcher saves it the next time you switch.'
        Update-Tooltip
    } catch { Show-Error "Adding an account failed: $($_.Exception.Message)"; try { Start-ClaudeDesktop } catch {} }
}

function Invoke-SaveNow {
    $name = Ask-Name 'Name for the account signed in right now (for example its email):' "Account $(@(Get-Accounts $AppHome).Count + 1)"
    if (-not $name) { return }
    if (-not (Confirm-Box "Claude will close and reopen to save '$name'. Continue?")) { return }
    try {
        Assert-ClaudeInstalled
        Stop-ClaudeDesktop $DataDir
        [void](Save-LiveAsAccount $DataDir $AppHome $name)
        Write-Log "Saved current account as $name"
        Start-ClaudeDesktop
        Update-Tooltip
    } catch { Show-Error "Saving failed: $($_.Exception.Message)"; try { Start-ClaudeDesktop } catch {} }
}

function Invoke-Rename($acct) {
    $name = Ask-Name "New name for '$($acct.name)':" $acct.name
    if (-not $name) { return }
    $all = @(Get-Accounts $AppHome)
    ($all | Where-Object { $_.id -eq $acct.id }).name = $name
    Set-Accounts $AppHome $all
    Update-Tooltip
}

function Invoke-Remove($acct) {
    if (-not (Confirm-Box "Remove the saved login for '$($acct.name)'?`n`nThis deletes only the switcher's copy. If it's the account signed in now, Claude stays signed in.")) { return }
    $all = @(Get-Accounts $AppHome | Where-Object { $_.id -ne $acct.id })
    Set-Accounts $AppHome $all
    $dir = Get-SnapDir $AppHome $acct.id
    if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
    Write-Log "Removed $($acct.name)"
    Update-Tooltip
}

function Set-StartWithWindows([bool]$on) {
    if ($on) {
        $sh = New-Object -ComObject WScript.Shell
        $lnk = $sh.CreateShortcut($Startup)
        $lnk.TargetPath = 'wscript.exe'
        $lnk.Arguments = "`"$Launcher`""
        $lnk.WorkingDirectory = $PSScriptRoot
        $lnk.Description = $AppName
        $lnk.Save()
    } elseif (Test-Path -LiteralPath $Startup) { Remove-Item -LiteralPath $Startup -Force }
}

function Update-Tooltip {
    $a = Get-ActiveAccount
    $t = if ($a) { "Claude: $($a.name)" } elseif (Test-LiveSignedIn $DataDir) { 'Claude: current account not saved yet' } else { 'Claude: signed out' }
    if ($t.Length -gt 63) { $t = $t.Substring(0, 63) }
    $tray.Text = $t
}

function Build-Menu {
    $menu.Items.Clear()
    $title = $menu.Items.Add('Claude accounts'); $title.Enabled = $false
    $title.Font = New-Object System.Drawing.Font($title.Font, [System.Drawing.FontStyle]::Bold)

    $accounts = @(Get-Accounts $AppHome)
    $active = Get-ActiveAccount
    foreach ($a in $accounts) {
        $item = $menu.Items.Add($a.name)
        $item.Tag = $a
        if ($active -and $active.id -eq $a.id) { $item.Checked = $true; $item.ToolTipText = 'Signed in now' }
        else { $item.add_Click({ param($s, $e) Invoke-Switch $s.Tag }) }
    }
    if (-not $active -and (Test-LiveSignedIn $DataDir)) {
        $cur = $menu.Items.Add('Signed in now: not saved yet'); $cur.Enabled = $false
        $save = $menu.Items.Add('Save the current account...'); $save.add_Click({ Invoke-SaveNow })
    }
    if ($accounts.Count -eq 0 -and -not (Test-LiveSignedIn $DataDir)) {
        $none = $menu.Items.Add('No accounts yet. Sign in to Claude first.'); $none.Enabled = $false
    }

    [void]$menu.Items.Add('-')
    $add = $menu.Items.Add('Add another account...'); $add.add_Click({ Invoke-AddAccount })

    if ($accounts.Count -gt 0) {
        $ren = New-Object System.Windows.Forms.ToolStripMenuItem('Rename')
        $rem = New-Object System.Windows.Forms.ToolStripMenuItem('Remove')
        foreach ($a in $accounts) {
            $r = $ren.DropDownItems.Add($a.name); $r.Tag = $a; $r.add_Click({ param($s, $e) Invoke-Rename $s.Tag })
            $d = $rem.DropDownItems.Add($a.name); $d.Tag = $a; $d.add_Click({ param($s, $e) Invoke-Remove $s.Tag })
        }
        [void]$menu.Items.Add($ren); [void]$menu.Items.Add($rem)
    }

    [void]$menu.Items.Add('-')
    $open = $menu.Items.Add('Open Claude'); $open.add_Click({ try { Start-ClaudeDesktop } catch { Show-Error $_.Exception.Message } })
    $auto = New-Object System.Windows.Forms.ToolStripMenuItem('Start with Windows')
    $auto.Checked = (Test-Path -LiteralPath $Startup)
    $auto.add_Click({ param($s, $e) Set-StartWithWindows (-not $s.Checked) })
    [void]$menu.Items.Add($auto)
    $about = $menu.Items.Add("About (v$AppVersion)"); $about.add_Click({ Start-Process $RepoUrl })
    $quit = $menu.Items.Add('Quit switcher'); $quit.add_Click({ $tray.Visible = $false; [System.Windows.Forms.Application]::Exit() })
}

# ---------- tray icon ----------

function New-TrayIcon {
    # Claude's icon with a small swap badge, so it isn't confused with Claude's own tray icon.
    $bmp = New-Object System.Drawing.Bitmap 32, 32
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $g.InterpolationMode = 'HighQualityBicubic'
    $base = $null
    try { $exe = Get-ClaudeDesktopExe; if ($exe) { $base = [System.Drawing.Icon]::ExtractAssociatedIcon($exe) } } catch {}
    if ($base) { $g.DrawImage($base.ToBitmap(), 0, 0, 32, 32) }
    else { $g.FillEllipse((New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(217, 119, 87))), 1, 1, 30, 30) }

    # Badge: dark circle, bottom right, with two white arrows.
    $g.FillEllipse((New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(32, 32, 32))), 14, 14, 18, 18)
    $g.DrawEllipse((New-Object System.Drawing.Pen ([System.Drawing.Color]::White), 1.5), 14.75, 14.75, 16.5, 16.5)
    $pen = New-Object System.Drawing.Pen ([System.Drawing.Color]::White), 2
    $pen.EndCap = 'ArrowAnchor'
    $g.DrawLine($pen, 18, 20.5, 28, 20.5)
    $g.DrawLine($pen, 28, 25.5, 18, 25.5)
    $g.Dispose()
    return [System.Drawing.Icon]::FromHandle($bmp.GetHicon())
}

$menu = New-Object System.Windows.Forms.ContextMenuStrip
$menu.ShowItemToolTips = $true
$menu.add_Opening({ try { Build-Menu } catch { Write-Log "menu: $($_.Exception.Message)" } })

$tray = New-Object System.Windows.Forms.NotifyIcon
$tray.Icon = New-TrayIcon
$tray.ContextMenuStrip = $menu
$tray.Visible = $true
# Left-click opens the same menu.
$tray.add_MouseUp({ param($s, $e)
    if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) {
        $m = [System.Windows.Forms.NotifyIcon].GetMethod('ShowContextMenu', [System.Reflection.BindingFlags]'Instance,NonPublic')
        $m.Invoke($tray, $null)
    }
})
Build-Menu
Update-Tooltip
Write-Log "Started v$AppVersion"
if (-not (Test-ClaudeDesktopInstalled $DataDir)) { Notify "Claude desktop app data not found. Install Claude and sign in, then use this icon." }

[System.Windows.Forms.Application]::Run()
$tray.Dispose()
$mutex.ReleaseMutex()
