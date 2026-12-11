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
# Antigravity (Google's Gemini coding app, the "Antigravity" app only;
# the separate "Antigravity IDE" app is never touched).
# Its sign-in is a few rows in a VS Code style settings database:
# %APPDATA%\Antigravity\User\globalStorage\state.vscdb, table ItemTable.
# =====================================================================

$script:AgAuthKeys = @(
    'antigravityAuthStatus',
    'antigravityUnifiedStateSync.oauthToken',
    'antigravityUnifiedStateSync.userStatus',
    'antigravityUnifiedStateSync.modelCredits',
    'antigravityUnifiedStateSync.enterprisePreferences',
    'antigravity.profileUrl'
)
$script:AgRequiredKeys = @('antigravityAuthStatus', 'antigravityUnifiedStateSync.oauthToken')

if (-not ('AgSqlite' -as [type])) {
    # A tiny wrapper around Windows' built-in SQLite (winsqlite3.dll), so nothing extra has to be installed.
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public class AgItem {
    public string Key;
    public bool IsText;
    public byte[] Data;
}

public static class AgSqlite {
    const string L = "winsqlite3.dll";
    const CallingConvention C = CallingConvention.StdCall;
    [DllImport(L, CallingConvention = C)] static extern int sqlite3_open_v2(byte[] file, out IntPtr db, int flags, IntPtr vfs);
    [DllImport(L, CallingConvention = C)] static extern int sqlite3_close_v2(IntPtr db);
    [DllImport(L, CallingConvention = C)] static extern int sqlite3_busy_timeout(IntPtr db, int ms);
    [DllImport(L, CallingConvention = C)] static extern int sqlite3_prepare_v2(IntPtr db, byte[] sql, int n, out IntPtr stmt, IntPtr tail);
    [DllImport(L, CallingConvention = C)] static extern int sqlite3_step(IntPtr stmt);
    [DllImport(L, CallingConvention = C)] static extern int sqlite3_finalize(IntPtr stmt);
    [DllImport(L, CallingConvention = C)] static extern int sqlite3_bind_text(IntPtr stmt, int i, byte[] v, int n, IntPtr destructor);
    [DllImport(L, CallingConvention = C)] static extern int sqlite3_bind_blob(IntPtr stmt, int i, byte[] v, int n, IntPtr destructor);
    [DllImport(L, CallingConvention = C)] static extern int sqlite3_column_type(IntPtr stmt, int i);
    [DllImport(L, CallingConvention = C)] static extern IntPtr sqlite3_column_blob(IntPtr stmt, int i);
    [DllImport(L, CallingConvention = C)] static extern int sqlite3_column_bytes(IntPtr stmt, int i);
    [DllImport(L, CallingConvention = C)] static extern IntPtr sqlite3_errmsg(IntPtr db);

    const int ROW = 100, DONE = 101;
    static readonly IntPtr TRANSIENT = new IntPtr(-1);

    static byte[] Z(string s) { return Encoding.UTF8.GetBytes(s + "\0"); }

    static IntPtr Open(string path, int flags) {
        IntPtr db;
        int rc = sqlite3_open_v2(Z(path), out db, flags, IntPtr.Zero);
        if (rc != 0) { string m = Err(db); sqlite3_close_v2(db); throw new Exception("Could not open " + path + ": " + m); }
        sqlite3_busy_timeout(db, 5000);
        return db;
    }

    static string Err(IntPtr db) { return db == IntPtr.Zero ? "out of memory" : Marshal.PtrToStringAnsi(sqlite3_errmsg(db)); }

    static IntPtr Prep(IntPtr db, string sql) {
        IntPtr st;
        byte[] b = Z(sql);
        if (sqlite3_prepare_v2(db, b, b.Length, out st, IntPtr.Zero) != 0) throw new Exception(Err(db));
        return st;
    }

    static void Run(IntPtr db, string sql) {
        IntPtr st = Prep(db, sql);
        try { int rc = sqlite3_step(st); if (rc != DONE && rc != ROW) throw new Exception(Err(db)); }
        finally { sqlite3_finalize(st); }
    }

    public static AgItem[] Read(string path, string[] keys) {
        var list = new List<AgItem>();
        IntPtr db = Open(path, 1); // read only
        try {
            IntPtr st = Prep(db, "SELECT value FROM ItemTable WHERE key = ?");
            try {
                foreach (string k in keys) {
                    byte[] kb = Encoding.UTF8.GetBytes(k);
                    sqlite3_bind_text(st, 1, kb, kb.Length, TRANSIENT);
                    int rc = sqlite3_step(st);
                    if (rc == ROW) {
                        int type = sqlite3_column_type(st, 0);
                        IntPtr p = sqlite3_column_blob(st, 0);
                        int n = sqlite3_column_bytes(st, 0);
                        byte[] data = new byte[n];
                        if (n > 0) Marshal.Copy(p, data, 0, n);
                        list.Add(new AgItem { Key = k, IsText = (type != 4), Data = data });
                    } else if (rc != DONE) throw new Exception(Err(db));
                    sqlite3_reset(st);
                }
            } finally { sqlite3_finalize(st); }
        } finally { sqlite3_close_v2(db); }
        return list.ToArray();
    }

    [DllImport(L, CallingConvention = C)] static extern int sqlite3_reset(IntPtr stmt);

    // Writes (or replaces) the given rows and deletes the listed keys, all in one transaction.
    public static void Write(string path, AgItem[] items, string[] deleteKeys) {
        IntPtr db = Open(path, 2); // read/write, never creates a file
        try {
            Run(db, "BEGIN IMMEDIATE");
            try {
                IntPtr del = Prep(db, "DELETE FROM ItemTable WHERE key = ?");
                try {
                    foreach (string k in deleteKeys) {
                        byte[] kb = Encoding.UTF8.GetBytes(k);
                        sqlite3_bind_text(del, 1, kb, kb.Length, TRANSIENT);
                        if (sqlite3_step(del) != DONE) throw new Exception(Err(db));
                        sqlite3_reset(del);
                    }
                } finally { sqlite3_finalize(del); }
                IntPtr ins = Prep(db, "INSERT OR REPLACE INTO ItemTable (key, value) VALUES (?, ?)");
                try {
                    foreach (AgItem it in items) {
                        byte[] kb = Encoding.UTF8.GetBytes(it.Key);
                        sqlite3_bind_text(ins, 1, kb, kb.Length, TRANSIENT);
                        byte[] v = (it.Data != null && it.Data.Length > 0) ? it.Data : new byte[] { 0 };
                        int n = (it.Data == null) ? 0 : it.Data.Length;
                        if (it.IsText) sqlite3_bind_text(ins, 2, v, n, TRANSIENT);
                        else sqlite3_bind_blob(ins, 2, v, n, TRANSIENT);
                        if (sqlite3_step(ins) != DONE) throw new Exception(Err(db));
                        sqlite3_reset(ins);
                    }
                } finally { sqlite3_finalize(ins); }
                Run(db, "COMMIT");
            } catch { try { Run(db, "ROLLBACK"); } catch { } throw; }
        } finally { sqlite3_close_v2(db); }
    }

    // Used by the tests to build a fake database.
    public static void Exec(string path, string sql) {
        IntPtr db = Open(path, 6); // read/write/create
        try { Run(db, sql); } finally { sqlite3_close_v2(db); }
    }
}
'@
}

function Get-AntigravityDataDir {
    if ($env:ANTIGRAVITY_DATA) { return $env:ANTIGRAVITY_DATA }
    return (Join-Path $env:APPDATA 'Antigravity')
}

function Get-AntigravityDb([string]$AgData) { Join-Path $AgData 'User\globalStorage\state.vscdb' }

function Get-AntigravityIdentity([string]$AgData) {
    # Who is signed in, read from the antigravityAuthStatus row. Returns $null if nobody is.
    $db = Get-AntigravityDb $AgData
    if (-not (Test-Path -LiteralPath $db)) { return $null }
    $rows = @([AgSqlite]::Read($db, [string[]]$script:AgRequiredKeys))
    if ($rows.Count -lt $script:AgRequiredKeys.Count) { return $null }
    $status = $rows | Where-Object { $_.Key -eq 'antigravityAuthStatus' }
    try { $j = (New-JsonSerializer).DeserializeObject([System.Text.Encoding]::UTF8.GetString($status.Data)) } catch { return $null }
    if (-not $j -or -not $j['email']) { return $null }
    $email = ([string]$j['email']).Trim()
    return [pscustomobject]@{ key = $email.ToLowerInvariant(); label = $email }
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

function Get-AntigravitySnapFile([string]$Home_, [string]$Id) { Join-Path (Join-Path (Join-Path $Home_ 'antigravity') $Id) 'signin.json' }

function Get-ActiveAntigravityAccount([string]$AgData, [string]$Home_) {
    $who = Get-AntigravityIdentity $AgData
    if (-not $who) { return $null }
    Get-AntigravityAccounts $Home_ | Where-Object { $_.key -eq $who.key } | Select-Object -First 1
}

function Export-AntigravitySignIn([string]$AgData, [string]$File) {
    # Copies the sign-in rows into a JSON file. Reading is safe while Antigravity runs.
    $rows = @([AgSqlite]::Read((Get-AntigravityDb $AgData), [string[]]$script:AgAuthKeys))
    $items = @{}
    foreach ($r in $rows) { $items[$r.Key] = @{ text = [bool]$r.IsText; b64 = [Convert]::ToBase64String($r.Data) } }
    foreach ($k in $script:AgRequiredKeys) { if (-not $items.ContainsKey($k)) { throw "Antigravity is not signed in (missing $k)." } }
    New-Item -ItemType Directory -Path (Split-Path $File -Parent) -Force | Out-Null
    Write-JsonFile "$File.new" @{ version = 1; items = $items }
    Move-Item -LiteralPath "$File.new" -Destination $File -Force
}

function Save-AntigravityLive([string]$AgData, [string]$Home_) {
    # Saves the signed-in Antigravity account (adds it, or refreshes its saved copy).
    $who = Get-AntigravityIdentity $AgData
    if (-not $who) { return $null }
    $accounts = @(Get-AntigravityAccounts $Home_)
    $acct = $accounts | Where-Object { $_.key -eq $who.key } | Select-Object -First 1
    if (-not $acct) {
        $acct = [pscustomobject]@{ id = [guid]::NewGuid().ToString('N').Substring(0, 12); name = $who.label; key = $who.key }
        $accounts += $acct
    }
    Export-AntigravitySignIn $AgData (Get-AntigravitySnapFile $Home_ $acct.id)
    Set-AntigravityAccounts $Home_ $accounts
    return $acct
}

function Restore-AntigravityAccount([string]$AgData, [string]$Home_, [string]$Id) {
    # Antigravity must be closed: it keeps these rows in memory and writes them back when it exits.
    $src = Get-AntigravitySnapFile $Home_ $Id
    $snap = Read-JsonFile $src
    if (-not $snap -or -not $snap['items']) { throw "Saved Antigravity sign-in is missing: $src" }
    $items = New-Object System.Collections.Generic.List[AgItem]
    foreach ($k in $snap['items'].Keys) {
        if ($script:AgAuthKeys -notcontains $k) { continue }
        $it = New-Object AgItem
        $it.Key = $k; $it.IsText = [bool]$snap['items'][$k]['text']; $it.Data = [Convert]::FromBase64String([string]$snap['items'][$k]['b64'])
        $items.Add($it)
    }
    $stale = @($script:AgAuthKeys | Where-Object { -not $snap['items'].ContainsKey($_) })
    [AgSqlite]::Write((Get-AntigravityDb $AgData), $items.ToArray(), [string[]]$stale)
}

function Clear-AntigravityAuth([string]$AgData) {
    $db = Get-AntigravityDb $AgData
    if (Test-Path -LiteralPath $db) { [AgSqlite]::Write($db, [AgItem[]]@(), [string[]]$script:AgAuthKeys) }
}

function Save-AntigravityBackup([string]$AgData, [string]$Home_) {
    # A copy of the whole settings database before anything is changed. Keeps the last 5.
    $db = Get-AntigravityDb $AgData
    if (-not (Test-Path -LiteralPath $db)) { return }
    $root = Join-Path $Home_ 'backups\antigravity'
    New-Item -ItemType Directory -Path $root -Force | Out-Null
    Copy-Item -LiteralPath $db -Destination (Join-Path $root ("state-" + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.vscdb'))
    Get-ChildItem -LiteralPath $root -File | Sort-Object Name -Descending | Select-Object -Skip 5 | Remove-Item -Force
}

function Get-AntigravityInstallDir { Join-Path $env:LOCALAPPDATA 'Programs\Antigravity' }

function Get-AntigravityExe {
    $exe = Join-Path (Get-AntigravityInstallDir) 'Antigravity.exe'
    if (Test-Path -LiteralPath $exe) { return $exe }
    return $null
}

function Test-AntigravityInstalled([string]$AgData) {
    return ([bool](Get-AntigravityExe) -and (Test-Path -LiteralPath (Get-AntigravityDb $AgData)))
}

function Get-AntigravityProcesses {
    # Everything running from the Antigravity install folder (the app and its language server).
    # "Antigravity IDE" lives in a different folder, so it never matches.
    $dir = (Get-AntigravityInstallDir) + '\'
    Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($dir, [StringComparison]::OrdinalIgnoreCase) }
}

function Stop-Antigravity([string]$AgData, [int]$TimeoutSec = 30) {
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
                # All windows are gone; what is left is background helpers.
                $procs | Stop-Process -Force -ErrorAction SilentlyContinue
            }
        }
        Start-Sleep -Milliseconds 500
    }
    $db = Get-AntigravityDb $AgData
    $until = (Get-Date).AddSeconds(10)
    while ((Test-Path -LiteralPath $db) -and (Get-Date) -lt $until) {
        try { $fs = [System.IO.File]::Open($db, 'Open', 'ReadWrite', 'None'); $fs.Close(); break }
        catch { Start-Sleep -Milliseconds 300 }
    }
    return $true
}

function Start-Antigravity {
    $exe = Get-AntigravityExe
    if (-not $exe) { throw 'Could not find Antigravity to start it.' }
    Start-Process -FilePath $exe
}
