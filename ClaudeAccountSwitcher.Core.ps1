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

# =====================================================================
# ChatGPT desktop app (OpenAI's ChatGPT / Codex app for Windows)
# Its sign-in is one file: <CodexHome>\auth.json (default %USERPROFILE%\.codex).
# =====================================================================

function Get-CodexHome {
    if ($env:CODEX_HOME) { return $env:CODEX_HOME }
    return (Join-Path $env:USERPROFILE '.codex')
}

function ConvertFrom-JwtPayload([string]$Jwt) {
    $parts = $Jwt.Split('.')
    if ($parts.Count -lt 2) { return $null }
    $b64 = $parts[1].Replace('-', '+').Replace('_', '/')
    while ($b64.Length % 4) { $b64 += '=' }
    $json = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($b64))
    return (New-JsonSerializer).DeserializeObject($json)
}

function Get-ChatGptIdentity([string]$AuthPath) {
    # Reads who an auth.json belongs to, offline, from its id_token. Returns $null if there's no sign-in.
    $auth = Read-JsonFile $AuthPath
    if (-not $auth) { return $null }
    $tokens = if ($auth.ContainsKey('tokens')) { $auth['tokens'] } else { $null }
    if ($tokens -and $tokens['id_token']) {
        $claims = ConvertFrom-JwtPayload ([string]$tokens['id_token'])
        $oa = if ($claims -and $claims.ContainsKey('https://api.openai.com/auth')) { $claims['https://api.openai.com/auth'] } else { @{} }
        $email = if ($claims) { [string]$claims['email'] } else { '' }
        $acct = if ($tokens['account_id']) { [string]$tokens['account_id'] } else { [string]$oa['chatgpt_account_id'] }
        $user = [string]$oa['chatgpt_user_id']
        $plan = [string]$oa['chatgpt_plan_type']
        if (-not $acct -and -not $email) { return $null }
        $label = if ($email) { $email } else { 'ChatGPT account' }
        if ($plan) { $label = "$label ($plan)" }
        return [pscustomobject]@{ key = "$user|$acct|$email"; label = $label }
    }
    if ($auth['OPENAI_API_KEY']) {
        $k = [string]$auth['OPENAI_API_KEY']
        return [pscustomobject]@{ key = "apikey|" + $k.Substring([Math]::Max(0, $k.Length - 6)); label = 'API key ...' + $k.Substring([Math]::Max(0, $k.Length - 4)) }
    }
    return $null
}

function Get-ChatGptAccounts([string]$Home_) {
    $list = Read-JsonFile (Join-Path $Home_ 'chatgpt-accounts.json')
    $out = @()
    if ($list) { foreach ($a in $list) { $out += [pscustomobject]@{ id = $a['id']; name = $a['name']; key = $a['key'] } } }
    return $out
}

function Set-ChatGptAccounts([string]$Home_, $Accounts) {
    $arr = New-Object System.Collections.ArrayList
    foreach ($a in $Accounts) { [void]$arr.Add(@{ id = $a.id; name = $a.name; key = $a.key }) }
    New-Item -ItemType Directory -Path $Home_ -Force | Out-Null
    Write-JsonFile (Join-Path $Home_ 'chatgpt-accounts.json') $arr
}

function Get-ChatGptSnapFile([string]$Home_, [string]$Id) { Join-Path (Join-Path (Join-Path $Home_ 'chatgpt') $Id) 'auth.json' }

function Get-ActiveChatGptAccount([string]$CodexHome, [string]$Home_) {
    $who = Get-ChatGptIdentity (Join-Path $CodexHome 'auth.json')
    if (-not $who) { return $null }
    Get-ChatGptAccounts $Home_ | Where-Object { $_.key -eq $who.key } | Select-Object -First 1
}

function Save-ChatGptLive([string]$CodexHome, [string]$Home_) {
    # Saves the signed-in ChatGPT account (adds it, or refreshes its saved copy). Safe while the app runs.
    $live = Join-Path $CodexHome 'auth.json'
    $who = Get-ChatGptIdentity $live
    if (-not $who) { return $null }
    $accounts = @(Get-ChatGptAccounts $Home_)
    $acct = $accounts | Where-Object { $_.key -eq $who.key } | Select-Object -First 1
    if (-not $acct) {
        $acct = [pscustomobject]@{ id = [guid]::NewGuid().ToString('N').Substring(0, 12); name = $who.label; key = $who.key }
        $accounts += $acct
    }
    $dst = Get-ChatGptSnapFile $Home_ $acct.id
    New-Item -ItemType Directory -Path (Split-Path $dst -Parent) -Force | Out-Null
    Copy-Item -LiteralPath $live -Destination "$dst.new" -Force
    Move-Item -LiteralPath "$dst.new" -Destination $dst -Force
    Set-ChatGptAccounts $Home_ $accounts
    return $acct
}

function Restore-ChatGptAccount([string]$CodexHome, [string]$Home_, [string]$Id) {
    $src = Get-ChatGptSnapFile $Home_ $Id
    if (-not (Test-Path -LiteralPath $src)) { throw "Saved ChatGPT sign-in is missing: $src" }
    New-Item -ItemType Directory -Path $CodexHome -Force | Out-Null
    $live = Join-Path $CodexHome 'auth.json'
    Copy-Item -LiteralPath $src -Destination "$live.switcher-tmp" -Force
    Move-Item -LiteralPath "$live.switcher-tmp" -Destination $live -Force
}

function Clear-ChatGptAuth([string]$CodexHome) {
    $live = Join-Path $CodexHome 'auth.json'
    if (Test-Path -LiteralPath $live) { Remove-Item -LiteralPath $live -Force }
}

function Save-ChatGptBackup([string]$CodexHome, [string]$Home_) {
    $live = Join-Path $CodexHome 'auth.json'
    if (-not (Test-Path -LiteralPath $live)) { return }
    $root = Join-Path $Home_ 'backups\chatgpt'
    New-Item -ItemType Directory -Path $root -Force | Out-Null
    Copy-Item -LiteralPath $live -Destination (Join-Path $root ("auth-" + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.json'))
    Get-ChildItem -LiteralPath $root -File | Sort-Object Name -Descending | Select-Object -Skip 5 | Remove-Item -Force
}

function Get-ChatGptDesktopProcesses {
    # The ChatGPT app and the helpers it starts from its own folders. A Codex CLI you installed yourself is left alone.
    $helpers = Join-Path $env:LOCALAPPDATA 'OpenAI\Codex\'
    Get-Process -ErrorAction SilentlyContinue | Where-Object {
        $_.Path -and (
            ($_.Path -like '*\WindowsApps\OpenAI.Codex_*' -or $_.Path -like '*\WindowsApps\OpenAI.ChatGPT*') -or
            ($_.Path -like "$helpers*" -and $_.Name -like 'codex*'))
    }
}

function Test-ChatGptDesktopInstalled {
    return ([bool](Get-AppxPackage -Name 'OpenAI.Codex' -ErrorAction SilentlyContinue) -or [bool](Get-AppxPackage -Name 'OpenAI.ChatGPT*' -ErrorAction SilentlyContinue))
}

function Stop-ChatGptDesktop([int]$TimeoutSec = 20) {
    foreach ($p in Get-ChatGptDesktopProcesses) { try { [void]$p.CloseMainWindow() } catch {} }
    Start-Sleep -Milliseconds 1500
    Get-ChatGptDesktopProcesses | Stop-Process -Force -ErrorAction SilentlyContinue
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-ChatGptDesktopProcesses) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 300 }
    if (Get-ChatGptDesktopProcesses) { throw 'ChatGPT did not close. Close it and try again.' }
}

function Start-ChatGptDesktop {
    $app = Get-StartApps | Where-Object { $_.AppID -like 'OpenAI.Codex_*!*' -or $_.AppID -like 'OpenAI.ChatGPT*!*' } | Select-Object -First 1
    if ($app) { Start-Process "shell:AppsFolder\$($app.AppID)"; return }
    throw 'Could not find the ChatGPT desktop app to start it.'
}

function Get-ChatGptDesktopExe {
    $pkg = Get-AppxPackage -Name 'OpenAI.Codex' -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($pkg) { $exe = Join-Path $pkg.InstallLocation 'app\ChatGPT.exe'; if (Test-Path -LiteralPath $exe) { return $exe } }
    return $null
}

# =====================================================================
# Antigravity (Google's Gemini agent app). Only the app called "Antigravity";
# the separate "Antigravity IDE" app is never touched.
# Its sign-in is one Windows Credential Manager entry, "gemini:antigravity",
# that Antigravity's language server writes. It holds the Google OAuth token
# and the account email as JSON.
# =====================================================================

Add-Type -AssemblyName System.Security

if (-not ('AgCred' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;

public static class AgCred {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct CREDENTIAL {
        public int Flags; public int Type; public string TargetName; public string Comment;
        public long LastWritten; public int CredentialBlobSize; public IntPtr CredentialBlob; public int Persist;
        public int AttributeCount; public IntPtr Attributes; public string TargetAlias; public string UserName;
    }
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool CredRead(string target, int type, int flags, out IntPtr cred);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool CredWrite(ref CREDENTIAL cred, int flags);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool CredDelete(string target, int type, int flags);
    [DllImport("advapi32.dll")] static extern void CredFree(IntPtr cred);
    const int GENERIC = 1, NOT_FOUND = 1168, LOCAL_MACHINE = 2;

    // Returns the secret, or null if the entry doesn't exist.
    public static byte[] Read(string target, out string user) {
        IntPtr p;
        user = null;
        if (!CredRead(target, GENERIC, 0, out p)) {
            int e = Marshal.GetLastWin32Error();
            if (e == NOT_FOUND) return null;
            throw new Win32Exception(e);
        }
        try {
            var c = (CREDENTIAL)Marshal.PtrToStructure(p, typeof(CREDENTIAL));
            byte[] b = new byte[c.CredentialBlobSize];
            if (b.Length > 0) Marshal.Copy(c.CredentialBlob, b, 0, b.Length);
            user = c.UserName;
            return b;
        } finally { CredFree(p); }
    }

    public static void Write(string target, string user, byte[] secret) {
        var c = new CREDENTIAL { Type = GENERIC, TargetName = target, UserName = user, Persist = LOCAL_MACHINE, CredentialBlobSize = secret.Length };
        c.CredentialBlob = Marshal.AllocHGlobal(Math.Max(1, secret.Length));
        try {
            Marshal.Copy(secret, 0, c.CredentialBlob, secret.Length);
            if (!CredWrite(ref c, 0)) throw new Win32Exception(Marshal.GetLastWin32Error());
        } finally { Marshal.FreeHGlobal(c.CredentialBlob); }
    }

    // Returns false if there was nothing to delete.
    public static bool Delete(string target) {
        if (CredDelete(target, GENERIC, 0)) return true;
        int e = Marshal.GetLastWin32Error();
        if (e == NOT_FOUND) return false;
        throw new Win32Exception(e);
    }
}
'@
}

function Get-AntigravityCredTarget {
    # ANTIGRAVITY_CRED_TARGET lets the tests use a throwaway entry.
    if ($env:ANTIGRAVITY_CRED_TARGET) { return $env:ANTIGRAVITY_CRED_TARGET }
    return 'gemini:antigravity'
}

function Read-AntigravityCred {
    # Returns @{ user; secret } for the live sign-in, or $null if Antigravity is signed out.
    $user = $null
    $secret = [AgCred]::Read((Get-AntigravityCredTarget), [ref]$user)
    if ($null -eq $secret) { return $null }
    return @{ user = $user; secret = $secret }
}

function Get-AntigravityIdentityFromSecret([byte[]]$Secret) {
    try { $j = (New-JsonSerializer).DeserializeObject([System.Text.Encoding]::UTF8.GetString($Secret)) } catch { return $null }
    if (-not ($j -is [System.Collections.IDictionary])) { return $null }
    $tok = if ($j.ContainsKey('token')) { $j['token'] } else { $null }
    $email = if ($j.ContainsKey('id_token_email')) { ([string]$j['id_token_email']).Trim() } else { '' }
    if ($email) { return [pscustomobject]@{ key = $email.ToLowerInvariant(); label = $email } }
    if ($tok -and $tok['refresh_token']) {
        # No email in the entry: tell accounts apart by a hash of the refresh token.
        $h = [BitConverter]::ToString((New-Object Security.Cryptography.SHA256Managed).ComputeHash([Text.Encoding]::UTF8.GetBytes([string]$tok['refresh_token']))).Replace('-', '').Substring(0, 10)
        return [pscustomobject]@{ key = "token|$h"; label = 'Google account' }
    }
    return $null
}

function Get-AntigravityIdentity {
    # Who Antigravity is signed in as. Returns $null if nobody is.
    $c = Read-AntigravityCred
    if (-not $c) { return $null }
    return (Get-AntigravityIdentityFromSecret $c.secret)
}

function Get-AntigravityAccounts([string]$Home_) {
    $list = Read-JsonFile (Join-Path $Home_ 'antigravity-accounts.json')
    $out = @()
    if ($list) { foreach ($a in $list) { $out += [pscustomobject]@{ id = $a['id']; name = $a['name']; key = $a['key'] } } }
    return $out
}

function Set-AntigravityAccounts([string]$Home_, $Accounts) {
    $arr = New-Object System.Collections.ArrayList
    foreach ($a in $Accounts) { [void]$arr.Add(@{ id = $a.id; name = $a.name; key = $a.key }) }
    New-Item -ItemType Directory -Path $Home_ -Force | Out-Null
    Write-JsonFile (Join-Path $Home_ 'antigravity-accounts.json') $arr
}

function Get-AntigravitySnapFile([string]$Home_, [string]$Id) { Join-Path (Join-Path (Join-Path $Home_ 'antigravity') $Id) 'credential.bin' }

function Get-ActiveAntigravityAccount([string]$Home_) {
    $who = Get-AntigravityIdentity
    if (-not $who) { return $null }
    Get-AntigravityAccounts $Home_ | Where-Object { $_.key -eq $who.key } | Select-Object -First 1
}

function Export-AntigravityCred($Cred, [string]$File) {
    # Saved copies are encrypted for your Windows account (DPAPI), like Credential Manager itself.
    $json = (New-JsonSerializer).Serialize(@{ version = 2; user = $Cred.user; b64 = [Convert]::ToBase64String($Cred.secret) })
    $bytes = [Security.Cryptography.ProtectedData]::Protect([Text.Encoding]::UTF8.GetBytes($json), $null, 'CurrentUser')
    New-Item -ItemType Directory -Path (Split-Path $File -Parent) -Force | Out-Null
    [IO.File]::WriteAllBytes("$File.new", $bytes)
    Move-Item -LiteralPath "$File.new" -Destination $File -Force
}

function Import-AntigravityCred([string]$File) {
    $bytes = [Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes($File), $null, 'CurrentUser')
    $j = (New-JsonSerializer).DeserializeObject([Text.Encoding]::UTF8.GetString($bytes))
    return @{ user = [string]$j['user']; secret = [Convert]::FromBase64String([string]$j['b64']) }
}

function Save-AntigravityLive([string]$Home_) {
    # Saves the signed-in Antigravity account (adds it, or refreshes its saved copy). Safe while Antigravity runs.
    $c = Read-AntigravityCred
    if (-not $c) { return $null }
    $who = Get-AntigravityIdentityFromSecret $c.secret
    if (-not $who) { return $null }
    $accounts = @(Get-AntigravityAccounts $Home_)
    $acct = $accounts | Where-Object { $_.key -eq $who.key } | Select-Object -First 1
    if (-not $acct) {
        $acct = [pscustomobject]@{ id = [guid]::NewGuid().ToString('N').Substring(0, 12); name = $who.label; key = $who.key }
        $accounts += $acct
    }
    Export-AntigravityCred $c (Get-AntigravitySnapFile $Home_ $acct.id)
    Set-AntigravityAccounts $Home_ $accounts
    return $acct
}

function Restore-AntigravityAccount([string]$Home_, [string]$Id) {
    # Antigravity must be closed first: its language server keeps the token in memory and writes it back.
    $src = Get-AntigravitySnapFile $Home_ $Id
    if (-not (Test-Path -LiteralPath $src)) {
        throw "There is no saved login for this Antigravity account. Sign in to it in Antigravity once, then open this menu to save it."
    }
    $c = Import-AntigravityCred $src
    [AgCred]::Write((Get-AntigravityCredTarget), $c.user, $c.secret)
}

function Clear-AntigravityAuth {
    [void][AgCred]::Delete((Get-AntigravityCredTarget))
}

function Save-AntigravityBackup([string]$Home_) {
    # An encrypted copy of the live sign-in before anything is changed. Keeps the last 5.
    $c = Read-AntigravityCred
    if (-not $c) { return }
    $root = Join-Path $Home_ 'backups\antigravity'
    Export-AntigravityCred $c (Join-Path $root ("credential-" + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.bin'))
    Get-ChildItem -LiteralPath $root -File -Filter 'credential-*.bin' | Sort-Object Name -Descending | Select-Object -Skip 5 | Remove-Item -Force
}

function Get-AntigravityInstallDir { Join-Path $env:LOCALAPPDATA 'Programs\Antigravity' }

function Get-AntigravityExe {
    $exe = Join-Path (Get-AntigravityInstallDir) 'Antigravity.exe'
    if (Test-Path -LiteralPath $exe) { return $exe }
    return $null
}

function Test-AntigravityInstalled { return [bool](Get-AntigravityExe) }

function Get-AntigravityProcesses {
    # Everything running from the Antigravity install folder (the app and its language server).
    # "Antigravity IDE" lives in a different folder, so it never matches.
    $dir = (Get-AntigravityInstallDir) + '\'
    Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($dir, [StringComparison]::OrdinalIgnoreCase) }
}

function Stop-Antigravity([int]$TimeoutSec = 30) {
    # Closes every Antigravity window the normal way, so it saves its state and unsaved files.
    # Returns $false if a window is still open after the timeout (for example a "save changes?" prompt).
    # It never force-closes a window.
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    $asked = New-Object 'System.Collections.Generic.HashSet[long]'
    $noWindowSince = $null
    while ($procs = @(Get-AntigravityProcesses)) {
        $withWindow = @($procs | Where-Object { $_.Refresh(); $_.MainWindowHandle -ne [IntPtr]::Zero })
        if ($withWindow.Count) {
            $noWindowSince = $null
            if ((Get-Date) -gt $deadline) { return $false }
            foreach ($p in $withWindow) {
                # Ask each window once. Asking again could press Cancel on a save prompt.
                if ($asked.Add($p.MainWindowHandle.ToInt64())) { try { [void]$p.CloseMainWindow() } catch {} }
            }
        } else {
            if (-not $noWindowSince) { $noWindowSince = Get-Date }
            elseif (((Get-Date) - $noWindowSince).TotalSeconds -gt 10) {
                # All windows are gone; what is left is background helpers such as the language server.
                $procs | Stop-Process -Force -ErrorAction SilentlyContinue
            }
        }
        Start-Sleep -Milliseconds 500
    }
    return $true
}

function Start-Antigravity {
    $exe = Get-AntigravityExe
    if (-not $exe) { throw 'Could not find Antigravity to start it.' }
    Start-Process -FilePath $exe
}
