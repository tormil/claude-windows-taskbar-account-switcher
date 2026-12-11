# Claude Account Switcher for Windows
# A system tray icon that switches the Claude, ChatGPT and Antigravity desktop apps between accounts.
# https://github.com/tormil/claude-windows-taskbar-account-switcher
#
# Right-click (or left-click) the icon in the taskbar's system tray, next to the clock.

param()

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing, Microsoft.VisualBasic
. (Join-Path $PSScriptRoot 'ClaudeAccountSwitcher.Core.ps1')

$AppName    = 'Claude Account Switcher'
$AppVersion = '1.2.0'
$RepoUrl    = 'https://github.com/tormil/claude-windows-taskbar-account-switcher'

# Where Claude keeps its data, and where the switcher keeps saved accounts.
# Both can be overridden for testing.
$DataDir  = if ($env:CLAUDE_SWITCHER_DATA) { $env:CLAUDE_SWITCHER_DATA } else { Join-Path $env:APPDATA 'Claude' }
$AppHome  = if ($env:CLAUDE_SWITCHER_HOME) { $env:CLAUDE_SWITCHER_HOME } else { Join-Path $env:LOCALAPPDATA 'ClaudeAccountSwitcher' }
New-Item -ItemType Directory -Path $AppHome -Force | Out-Null
# Where the ChatGPT app keeps its sign-in (honours CODEX_HOME, like the app does).
$CodexHome = Get-CodexHome
# Where Antigravity keeps its settings database (ANTIGRAVITY_DATA overrides it for testing).
$AgData = Get-AntigravityDataDir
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
    $msg = "Add another Claude account:`n`n1. Claude closes, and the account signed in now is saved.`n2. Claude reopens on the sign-in screen.`n3. Sign in with the other account.`n`nDon't use Log out inside Claude. It can make the saved login stop working. Continue?"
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

# ---------- ChatGPT ----------

function Invoke-ChatGptSwitch($target) {
    if (-not (Confirm-Box "Switch ChatGPT to '$($target.name)'?`n`nChatGPT will close and reopen. Anything running in it, such as a reply or a Codex task, will stop.")) { return }
    try {
        Stop-ChatGptDesktop
        Save-ChatGptBackup $CodexHome $AppHome
        [void](Save-ChatGptLive $CodexHome $AppHome)
        Restore-ChatGptAccount $CodexHome $AppHome $target.id
        Write-Log "ChatGPT: switched to $($target.name)"
        Start-ChatGptDesktop
        Update-Tooltip
    } catch { Show-Error "Switching ChatGPT failed: $($_.Exception.Message)"; try { Start-ChatGptDesktop } catch {} }
}

function Invoke-ChatGptAdd {
    $msg = "Add another ChatGPT account:`n`n1. ChatGPT closes, and the account signed in now is saved.`n2. ChatGPT reopens on the sign-in screen.`n3. Sign in with the other account.`n`nDon't use Log out inside ChatGPT. It can make the saved login stop working. Continue?"
    if (-not (Confirm-Box $msg)) { return }
    try {
        Stop-ChatGptDesktop
        Save-ChatGptBackup $CodexHome $AppHome
        [void](Save-ChatGptLive $CodexHome $AppHome)
        Clear-ChatGptAuth $CodexHome
        Write-Log 'ChatGPT: cleared sign-in for adding an account'
        Start-ChatGptDesktop
        Notify 'Sign in to ChatGPT with the other account. The switcher saves it the next time you open this menu or switch.'
        Update-Tooltip
    } catch { Show-Error "Adding a ChatGPT account failed: $($_.Exception.Message)"; try { Start-ChatGptDesktop } catch {} }
}

function Invoke-ChatGptRename($acct) {
    $name = Ask-Name "New name for '$($acct.name)':" $acct.name
    if (-not $name) { return }
    $all = @(Get-ChatGptAccounts $AppHome)
    ($all | Where-Object { $_.id -eq $acct.id }).name = $name
    Set-ChatGptAccounts $AppHome $all
    Update-Tooltip
}

function Invoke-ChatGptRemove($acct) {
    if (-not (Confirm-Box "Remove the saved ChatGPT login for '$($acct.name)'?`n`nThis deletes only the switcher's copy. If it's the account signed in now, ChatGPT stays signed in, and the switcher saves it again the next time you open the menu.")) { return }
    Set-ChatGptAccounts $AppHome @(Get-ChatGptAccounts $AppHome | Where-Object { $_.id -ne $acct.id })
    $dir = Split-Path (Get-ChatGptSnapFile $AppHome $acct.id) -Parent
    if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
    Write-Log "ChatGPT: removed $($acct.name)"
    Update-Tooltip
}

# ---------- Antigravity ----------

$script:AgStillOpen = "Antigravity is still open. It may be asking whether to save a file.`n`nAnswer that, close Antigravity yourself, then pick the account again. Nothing was changed."

function Invoke-AntigravitySwitch($target) {
    if (-not (Confirm-Box "Switch Antigravity to '$($target.name)'?`n`nAntigravity will close and reopen. Its windows close the normal way, so your open files come back. An agent task that is running will stop.")) { return }
    try {
        Notify "Switching Antigravity to $($target.name)..."
        if (-not (Stop-Antigravity $AgData)) { Show-Error $script:AgStillOpen; return }
        Save-AntigravityBackup $AgData $AppHome
        [void](Save-AntigravityLive $AgData $AppHome)
        Restore-AntigravityAccount $AgData $AppHome $target.id
        Write-Log "Antigravity: switched to $($target.name)"
        Start-Antigravity
        Update-Tooltip
    } catch { Show-Error "Switching Antigravity failed: $($_.Exception.Message)"; try { if (-not (Get-AntigravityProcesses)) { Start-Antigravity } } catch {} }
}

function Invoke-AntigravityAdd {
    $msg = "Add another Antigravity account:`n`n1. Antigravity closes, and the account signed in now is saved.`n2. Antigravity reopens and asks you to sign in.`n3. Sign in with the other Google account.`n`nDon't use Sign out inside Antigravity. It can make the saved login stop working. Continue?"
    if (-not (Confirm-Box $msg)) { return }
    try {
        if (-not (Stop-Antigravity $AgData)) { Show-Error $script:AgStillOpen; return }
        Save-AntigravityBackup $AgData $AppHome
        [void](Save-AntigravityLive $AgData $AppHome)
        Clear-AntigravityAuth $AgData
        Write-Log 'Antigravity: cleared sign-in for adding an account'
        Start-Antigravity
        Notify 'Sign in to Antigravity with the other account. The switcher saves it the next time you open this menu or switch.'
        Update-Tooltip
    } catch { Show-Error "Adding an Antigravity account failed: $($_.Exception.Message)"; try { if (-not (Get-AntigravityProcesses)) { Start-Antigravity } } catch {} }
}

function Invoke-AntigravityRename($acct) {
    $name = Ask-Name "New name for '$($acct.name)':" $acct.name
    if (-not $name) { return }
    $all = @(Get-AntigravityAccounts $AppHome)
    ($all | Where-Object { $_.id -eq $acct.id }).name = $name
    Set-AntigravityAccounts $AppHome $all
    Update-Tooltip
}

function Invoke-AntigravityRemove($acct) {
    if (-not (Confirm-Box "Remove the saved Antigravity login for '$($acct.name)'?`n`nThis deletes only the switcher's copy. If it's the account signed in now, Antigravity stays signed in, and the switcher saves it again the next time you open the menu.")) { return }
    Set-AntigravityAccounts $AppHome @(Get-AntigravityAccounts $AppHome | Where-Object { $_.id -ne $acct.id })
    $dir = Split-Path (Get-AntigravitySnapFile $AppHome $acct.id) -Parent
    if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
    Write-Log "Antigravity: removed $($acct.name)"
    Update-Tooltip
}

# ---------- menu ----------

function Update-Tooltip {
    $a = Get-ActiveAccount
    $t = if ($a) { "Claude: $($a.name)" } elseif (Test-LiveSignedIn $DataDir) { 'Claude: not saved yet' } else { 'Claude: signed out' }
    if ($script:HasChatGpt) {
        $c = Get-ActiveChatGptAccount $CodexHome $AppHome
        $t += "`nChatGPT: " + $(if ($c) { $c.name } else { 'not saved yet' })
    }
    if ($script:HasAntigravity) {
        $g = try { Get-ActiveAntigravityAccount $AgData $AppHome } catch { $null }
        $t += "`nAntigravity: " + $(if ($g) { $g.name } else { 'not saved yet' })
    }
    # Windows allows 127 characters in a tray tooltip, but .NET's NotifyIcon.Text stops at 63.
    # Set the private field directly so three lines fit; fall back to 63 if that ever fails.
    if ($t.Length -gt 127) { $t = $t.Substring(0, 127) }
    try {
        $f = [Reflection.BindingFlags]'NonPublic,Instance'
        $type = [System.Windows.Forms.NotifyIcon]
        $type.GetField('text', $f).SetValue($tray, $t)
        if ($type.GetField('added', $f).GetValue($tray)) { [void]$type.GetMethod('UpdateIcon', $f).Invoke($tray, @($true)) }
    } catch {
        $tray.Text = $(if ($t.Length -gt 63) { $t.Substring(0, 63) } else { $t })
    }
}

function Add-Header([string]$text, $image) {
    # A label (not a disabled item) so the app icon stays in color and it can't be clicked.
    $h = New-Object System.Windows.Forms.ToolStripLabel($text)
    $h.Font = New-Object System.Drawing.Font($menu.Font, [System.Drawing.FontStyle]::Bold)
    $h.Margin = New-Object System.Windows.Forms.Padding(0, 3, 0, 2)
    if ($image) { $h.Image = $image; $h.ImageAlign = 'MiddleLeft'; $h.TextAlign = 'MiddleLeft' }
    [void]$menu.Items.Add($h)
}

function Build-Menu {
    $menu.Items.Clear()
    $script:HasChatGpt = Test-ChatGptDesktopInstalled
    $script:HasAntigravity = Test-AntigravityInstalled $AgData

    # Claude section
    Add-Header 'Claude' $script:ClaudeImage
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
    $add = $menu.Items.Add('Add another Claude account...'); $add.add_Click({ Invoke-AddAccount })

    # ChatGPT section
    $gptAccounts = @()
    if ($script:HasChatGpt) {
        # Keep the signed-in account's saved copy fresh (ChatGPT refreshes its tokens while running).
        $gptActive = Get-ActiveChatGptAccount $CodexHome $AppHome
        if ($gptActive) { try { [void](Save-ChatGptLive $CodexHome $AppHome) } catch { Write-Log "ChatGPT refresh: $($_.Exception.Message)" } }

        [void]$menu.Items.Add('-')
        Add-Header 'ChatGPT' $script:ChatGptImage
        $gptAccounts = @(Get-ChatGptAccounts $AppHome)
        foreach ($a in $gptAccounts) {
            $item = $menu.Items.Add($a.name)
            $item.Tag = $a
            if ($gptActive -and $gptActive.id -eq $a.id) { $item.Checked = $true; $item.ToolTipText = 'Signed in now' }
            else { $item.add_Click({ param($s, $e) Invoke-ChatGptSwitch $s.Tag }) }
        }
        $who = Get-ChatGptIdentity (Join-Path $CodexHome 'auth.json')
        if ($who -and -not $gptActive) {
            $save = $menu.Items.Add("Save $($who.label)"); $save.ToolTipText = 'Saves the account ChatGPT is signed in to now. ChatGPT keeps running.'
            $save.add_Click({ try { $n = Save-ChatGptLive $CodexHome $AppHome; Write-Log "ChatGPT: saved $($n.name)"; Notify "Saved $($n.name)"; Update-Tooltip } catch { Show-Error $_.Exception.Message } })
        }
        if (-not $who -and $gptAccounts.Count -eq 0) {
            $none = $menu.Items.Add('No accounts yet. Sign in to ChatGPT first.'); $none.Enabled = $false
        }
        $add = $menu.Items.Add('Add another ChatGPT account...'); $add.add_Click({ Invoke-ChatGptAdd })
    }

    # Antigravity section
    $agAccounts = @()
    if ($script:HasAntigravity) {
        $agWho = $null; $agActive = $null
        try {
            $agWho = Get-AntigravityIdentity $AgData
            $agActive = Get-ActiveAntigravityAccount $AgData $AppHome
            if ($agActive) { [void](Save-AntigravityLive $AgData $AppHome) }
        } catch { Write-Log "Antigravity refresh: $($_.Exception.Message)" }

        [void]$menu.Items.Add('-')
        Add-Header 'Antigravity' $script:AntigravityImage
        $agAccounts = @(Get-AntigravityAccounts $AppHome)
        foreach ($a in $agAccounts) {
            $item = $menu.Items.Add($a.name)
            $item.Tag = $a
            if ($agActive -and $agActive.id -eq $a.id) { $item.Checked = $true; $item.ToolTipText = 'Signed in now' }
            else { $item.add_Click({ param($s, $e) Invoke-AntigravitySwitch $s.Tag }) }
        }
        if ($agWho -and -not $agActive) {
            $save = $menu.Items.Add("Save $($agWho.label)"); $save.ToolTipText = 'Saves the account Antigravity is signed in to now. Antigravity keeps running.'
            $save.add_Click({ try { $n = Save-AntigravityLive $AgData $AppHome; Write-Log "Antigravity: saved $($n.name)"; Notify "Saved $($n.name)"; Update-Tooltip } catch { Show-Error $_.Exception.Message } })
        }
        if (-not $agWho -and $agAccounts.Count -eq 0) {
            $none = $menu.Items.Add('No accounts yet. Sign in to Antigravity first.'); $none.Enabled = $false
        }
        $add = $menu.Items.Add('Add another Antigravity account...'); $add.add_Click({ Invoke-AntigravityAdd })
    }

    if ($accounts.Count -gt 0 -or $gptAccounts.Count -gt 0 -or $agAccounts.Count -gt 0) {
        [void]$menu.Items.Add('-')
        $ren = New-Object System.Windows.Forms.ToolStripMenuItem('Rename')
        $rem = New-Object System.Windows.Forms.ToolStripMenuItem('Remove')
        foreach ($a in $accounts) {
            $r = $ren.DropDownItems.Add("Claude: $($a.name)"); $r.Tag = $a; $r.add_Click({ param($s, $e) Invoke-Rename $s.Tag })
            $d = $rem.DropDownItems.Add("Claude: $($a.name)"); $d.Tag = $a; $d.add_Click({ param($s, $e) Invoke-Remove $s.Tag })
        }
        foreach ($a in $gptAccounts) {
            $r = $ren.DropDownItems.Add("ChatGPT: $($a.name)"); $r.Tag = $a; $r.add_Click({ param($s, $e) Invoke-ChatGptRename $s.Tag })
            $d = $rem.DropDownItems.Add("ChatGPT: $($a.name)"); $d.Tag = $a; $d.add_Click({ param($s, $e) Invoke-ChatGptRemove $s.Tag })
        }
        foreach ($a in $agAccounts) {
            $r = $ren.DropDownItems.Add("Antigravity: $($a.name)"); $r.Tag = $a; $r.add_Click({ param($s, $e) Invoke-AntigravityRename $s.Tag })
            $d = $rem.DropDownItems.Add("Antigravity: $($a.name)"); $d.Tag = $a; $d.add_Click({ param($s, $e) Invoke-AntigravityRemove $s.Tag })
        }
        [void]$menu.Items.Add($ren); [void]$menu.Items.Add($rem)
    }

    [void]$menu.Items.Add('-')
    $open = $menu.Items.Add('Open Claude'); $open.add_Click({ try { Start-ClaudeDesktop } catch { Show-Error $_.Exception.Message } })
    if ($script:HasChatGpt) { $og = $menu.Items.Add('Open ChatGPT'); $og.add_Click({ try { Start-ChatGptDesktop } catch { Show-Error $_.Exception.Message } }) }
    if ($script:HasAntigravity) { $oa = $menu.Items.Add('Open Antigravity'); $oa.add_Click({ try { Start-Antigravity } catch { Show-Error $_.Exception.Message } }) }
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

function Get-SmallAppImage([string]$exe) {
    if (-not $exe) { return $null }
    try { return (New-Object System.Drawing.Bitmap ([System.Drawing.Icon]::ExtractAssociatedIcon($exe).ToBitmap()), 16, 16) } catch { return $null }
}
$script:ClaudeImage  = Get-SmallAppImage (Get-ClaudeDesktopExe)
$script:ChatGptImage = Get-SmallAppImage (Get-ChatGptDesktopExe)
$script:HasChatGpt   = Test-ChatGptDesktopInstalled
$script:AntigravityImage = Get-SmallAppImage (Get-AntigravityExe)
$script:HasAntigravity   = Test-AntigravityInstalled $AgData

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
if (-not (Test-ClaudeDesktopInstalled $DataDir) -and -not $script:HasChatGpt -and -not $script:HasAntigravity) { Notify "None of the supported apps (Claude, ChatGPT, Antigravity) was found. Install one and sign in, then use this icon." }

[System.Windows.Forms.Application]::Run()
$tray.Dispose()
$mutex.ReleaseMutex()
