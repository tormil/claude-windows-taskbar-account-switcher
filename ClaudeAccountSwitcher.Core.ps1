# Claude Account Switcher for Windows - core logic (no UI).
# https://github.com/tormil/claude-windows-taskbar-account-switcher
#
# Saves and restores the Claude desktop app's sign-in state per account.
# Dot-source this file. All functions take the Claude data folder as a parameter
# so they can be tested against a fake folder (see tests\Test-Core.ps1).

Add-Type -AssemblyName System.Web.Extensions

$script:AuthKeys  = @('oauth:tokenCacheV2', 'oauth:tokenCache', 'lastKnownAccountUuid')
# Paths (relative to the Claude data folder) that hold the signed-in web session.
$script:AuthPaths = @('Network\Cookies', 'Network\Cookies-journal', 'Local Storage', 'Session Storage', 'IndexedDB', 'WebStorage')

function New-JsonSerializer {
    $s = New-Object System.Web.Script.Serialization.JavaScriptSerializer
    $s.MaxJsonLength = [int]::MaxValue
    $s.RecursionLimit = 1000
    return $s
}

function Read-JsonFile([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    $text = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
    if ([string]::IsNullOrWhiteSpace($text)) { return $null }
    return (New-JsonSerializer).DeserializeObject($text)
}

function Write-JsonFile([string]$Path, $Object) {
    $text = (New-JsonSerializer).Serialize($Object)
    $tmp = "$Path.switcher-tmp"
    [System.IO.File]::WriteAllText($tmp, $text, (New-Object System.Text.UTF8Encoding($false)))
    Move-Item -LiteralPath $tmp -Destination $Path -Force
}

function Get-LiveAccountUuid([string]$DataDir) {
    $cfg = Read-JsonFile (Join-Path $DataDir 'config.json')
    if ($cfg -and $cfg.ContainsKey('lastKnownAccountUuid')) { return [string]$cfg['lastKnownAccountUuid'] }
    return $null
}

function Test-LiveSignedIn([string]$DataDir) {
    $cfg = Read-JsonFile (Join-Path $DataDir 'config.json')
    return [bool]($cfg -and ($cfg.ContainsKey('oauth:tokenCacheV2') -or $cfg.ContainsKey('oauth:tokenCache')))
}

function Save-AuthSnapshot([string]$DataDir, [string]$SnapDir) {
    # Copy the live sign-in state into $SnapDir (replacing what was there).
    $stage = "$SnapDir.new"
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
    New-Item -ItemType Directory -Path (Join-Path $stage 'files') -Force | Out-Null

    foreach ($rel in $script:AuthPaths) {
        $src = Join-Path $DataDir $rel
        if (Test-Path -LiteralPath $src) {
            $dst = Join-Path (Join-Path $stage 'files') $rel
            New-Item -ItemType Directory -Path (Split-Path $dst -Parent) -Force | Out-Null
            Copy-Item -LiteralPath $src -Destination $dst -Recurse -Force
        }
    }

    $cfg = Read-JsonFile (Join-Path $DataDir 'config.json')
    $auth = @{}
    if ($cfg) { foreach ($k in $script:AuthKeys) { if ($cfg.ContainsKey($k)) { $auth[$k] = $cfg[$k] } } }
    Write-JsonFile (Join-Path $stage 'auth.json') $auth

    # Swap in only after the copy fully succeeded.
    if (Test-Path -LiteralPath $SnapDir) { Remove-Item -LiteralPath $SnapDir -Recurse -Force }
    Move-Item -LiteralPath $stage -Destination $SnapDir
}

function Clear-LiveAuth([string]$DataDir) {
    # Sign the desktop app out locally (no server-side logout, so saved tokens stay valid).
    foreach ($rel in $script:AuthPaths) {
        $p = Join-Path $DataDir $rel
        if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Recurse -Force }
    }
    $cfgPath = Join-Path $DataDir 'config.json'
    $cfg = Read-JsonFile $cfgPath
    if ($cfg) {
        foreach ($k in $script:AuthKeys) { [void]$cfg.Remove($k) }
        Write-JsonFile $cfgPath $cfg
    }
}

function Restore-AuthSnapshot([string]$DataDir, [string]$SnapDir) {
    if (-not (Test-Path -LiteralPath (Join-Path $SnapDir 'auth.json'))) { throw "Saved account data is missing: $SnapDir" }
    Clear-LiveAuth $DataDir

    $files = Join-Path $SnapDir 'files'
    foreach ($rel in $script:AuthPaths) {
        $src = Join-Path $files $rel
        if (Test-Path -LiteralPath $src) {
            $dst = Join-Path $DataDir $rel
            New-Item -ItemType Directory -Path (Split-Path $dst -Parent) -Force | Out-Null
            Copy-Item -LiteralPath $src -Destination $dst -Recurse -Force
        }
    }

    $cfgPath = Join-Path $DataDir 'config.json'
    $cfg = Read-JsonFile $cfgPath
    if (-not $cfg) { $cfg = New-Object 'System.Collections.Generic.Dictionary[string,object]' }
    $auth = Read-JsonFile (Join-Path $SnapDir 'auth.json')
    if ($auth) { foreach ($k in $auth.Keys) { $cfg[$k] = $auth[$k] } }
    Write-JsonFile $cfgPath $cfg
}

# ---------- account list ----------

function Get-Accounts([string]$Home_) {
    $list = Read-JsonFile (Join-Path $Home_ 'accounts.json')
    $out = @()
    if ($list) { foreach ($a in $list) { $out += [pscustomobject]@{ id = $a['id']; name = $a['name']; uuid = $a['uuid'] } } }
    return $out
}

function Set-Accounts([string]$Home_, $Accounts) {
    $arr = New-Object System.Collections.ArrayList
    foreach ($a in $Accounts) { [void]$arr.Add(@{ id = $a.id; name = $a.name; uuid = $a.uuid }) }
    New-Item -ItemType Directory -Path $Home_ -Force | Out-Null
    Write-JsonFile (Join-Path $Home_ 'accounts.json') $arr
}

function Get-SnapDir([string]$Home_, [string]$Id) { Join-Path (Join-Path $Home_ 'accounts') $Id }

function Save-LiveAsAccount([string]$DataDir, [string]$Home_, [string]$Name) {
    # Saves the live sign-in. Updates an existing entry if the account UUID matches.
    $uuid = Get-LiveAccountUuid $DataDir
    $accounts = Get-Accounts $Home_
    $acct = $null
    if ($uuid) { $acct = $accounts | Where-Object { $_.uuid -eq $uuid } | Select-Object -First 1 }
    if (-not $acct) {
        $acct = [pscustomobject]@{ id = [guid]::NewGuid().ToString('N').Substring(0, 12); name = $Name; uuid = $uuid }
        $accounts = @($accounts) + $acct
    } elseif ($Name) { $acct.name = $Name }
    Save-AuthSnapshot $DataDir (Get-SnapDir $Home_ $acct.id)
    Set-Accounts $Home_ $accounts
    return $acct
}

function Save-SafetyBackup([string]$DataDir, [string]$Home_) {
    # Keep the last 5 copies of the live sign-in before anything destructive.
    if (-not (Test-LiveSignedIn $DataDir)) { return }
    $root = Join-Path $Home_ 'backups'
    New-Item -ItemType Directory -Path $root -Force | Out-Null
    Save-AuthSnapshot $DataDir (Join-Path $root (Get-Date -Format 'yyyyMMdd-HHmmss'))
    Get-ChildItem -LiteralPath $root -Directory | Sort-Object Name -Descending | Select-Object -Skip 5 |
        ForEach-Object { Remove-Item -LiteralPath $_.FullName -Recurse -Force }
}

# ---------- the desktop app process ----------

function Get-ClaudeDesktopProcesses {
    # The desktop app only: Microsoft Store / MSIX install or the classic installer.
    # Never touches the Claude Code CLI (also named claude.exe).
    Get-Process -Name 'claude' -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -and ($_.Path -like '*\WindowsApps\Claude_*\Claude.exe' -or $_.Path -like '*\AnthropicClaude\*') }
}

function Test-ClaudeDesktopInstalled([string]$DataDir) {
    return (Test-Path -LiteralPath (Join-Path $DataDir 'config.json'))
}

function Stop-ClaudeDesktop([string]$DataDir, [int]$TimeoutSec = 20) {
    foreach ($p in Get-ClaudeDesktopProcesses) { try { [void]$p.CloseMainWindow() } catch {} }
    Start-Sleep -Milliseconds 1500
    Get-ClaudeDesktopProcesses | Stop-Process -Force -ErrorAction SilentlyContinue
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-ClaudeDesktopProcesses) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 300 }
    if (Get-ClaudeDesktopProcesses) { throw 'Claude did not close. Close it from its tray icon and try again.' }
    # Wait until the cookie database is no longer locked.
    $cookies = Join-Path $DataDir 'Network\Cookies'
    while ((Test-Path -LiteralPath $cookies) -and (Get-Date) -lt $deadline) {
        try { $fs = [System.IO.File]::Open($cookies, 'Open', 'ReadWrite', 'None'); $fs.Close(); break }
        catch { Start-Sleep -Milliseconds 300 }
    }
}

function Get-ClaudeDesktopExe {
    # Path to the desktop app's Claude.exe (used for the tray icon), or $null.
    $pkg = Get-AppxPackage -Name 'Claude' -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($pkg) { $exe = Join-Path $pkg.InstallLocation 'app\Claude.exe'; if (Test-Path -LiteralPath $exe) { return $exe } }
    $classic = Join-Path $env:LOCALAPPDATA 'AnthropicClaude\claude.exe'
    if (Test-Path -LiteralPath $classic) { return $classic }
    return $null
}

function Start-ClaudeDesktop {
    $app = Get-StartApps | Where-Object { $_.AppID -like 'Claude_*!Claude' } | Select-Object -First 1
    if ($app) { Start-Process "shell:AppsFolder\$($app.AppID)"; return }
    $classic = Join-Path $env:LOCALAPPDATA 'AnthropicClaude\claude.exe'
    if (Test-Path -LiteralPath $classic) { Start-Process $classic; return }
    throw 'Could not find the Claude desktop app to start it.'
}
