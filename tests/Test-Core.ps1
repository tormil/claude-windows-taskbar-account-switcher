# Tests for ClaudeAccountSwitcher.Core.ps1 against fake Claude, ChatGPT and Antigravity data folders.
# Never reads or changes your real data.
# Run:  powershell -NoProfile -ExecutionPolicy Bypass -File tests\Test-Core.ps1
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\ClaudeAccountSwitcher.Core.ps1')

$root  = Join-Path ([IO.Path]::GetTempPath()) ("cas-test-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
$data  = Join-Path $root 'Claude'
$home_ = Join-Path $root 'switcher'
New-Item -ItemType Directory "$data\claude-code-sessions" -Force | Out-Null

# A config.json shaped like Claude's, with nested objects, arrays, numbers and booleans.
@'
{"locale":"en-US","userThemeMode":"system","first_launch_at":1764000000000,"hasTrackedInitialActivation":true,
 "lastSeenRequireCoworkFullVmSandbox":[],"bootPlaceholderColors":{},"updaterAppliedTimes":[1,2,3],
 "quickWindowPosition":{"x":10,"y":-20,"display":{"id":7,"scale":1.25}},"bootSidebarPlaceholder":[{"t":"a"}],
 "note":"quotes \" and <tags> & unicode é"}
'@ | Set-Content "$data\config.json" -Encoding UTF8

$fail = 0
function Check($name, $cond) { if ($cond) { "PASS  $name" } else { "FAIL  $name"; $script:fail++ } }

function Set-Live($tag) {
    $c = Read-JsonFile "$data\config.json"
    $c['oauth:tokenCacheV2'] = "TOKV2-$tag"; $c['oauth:tokenCache'] = "TOK-$tag"; $c['lastKnownAccountUuid'] = "uuid-$tag"
    Write-JsonFile "$data\config.json" $c
    foreach ($f in 'Network\Cookies', 'Local Storage\leveldb\000005.ldb', 'IndexedDB\x.leveldb\CURRENT', 'Session Storage\CURRENT', 'WebStorage\1\db') {
        New-Item -ItemType Directory (Split-Path "$data\$f" -Parent) -Force | Out-Null
        Set-Content "$data\$f" "web-$tag" -NoNewline
    }
}
function Live {
    $c = Read-JsonFile "$data\config.json"
    [pscustomobject]@{
        tok    = $c['oauth:tokenCacheV2']; uuid = $c['lastKnownAccountUuid']
        cookie = (Get-Content "$data\Network\Cookies" -Raw -ErrorAction SilentlyContinue)
        ls     = (Get-Content "$data\Local Storage\leveldb\000005.ldb" -Raw -ErrorAction SilentlyContinue)
    }
}
function OtherSettings {
    $c = Get-Content "$data\config.json" -Raw | ConvertFrom-Json
    foreach ($k in $AuthKeys) { $c.PSObject.Properties.Remove($k) }
    $c | ConvertTo-Json -Depth 50 -Compress
}

try {
    Set-Content "$data\claude-code-sessions\keep.txt" 'session data'
    Set-Live 'A'
    $baseline = OtherSettings

    $a = Save-LiveAsAccount $data $home_ 'Work'
    Check 'save A creates an entry' (@(Get-Accounts $home_).Count -eq 1 -and $a.uuid -eq 'uuid-A')

    Clear-LiveAuth $data
    $l = Live
    Check 'clear removes tokens and account id' (-not $l.tok -and -not $l.uuid)
    Check 'clear removes cookies and web storage' (-not (Test-Path "$data\Network\Cookies") -and -not (Test-Path "$data\Local Storage") -and -not (Test-Path "$data\IndexedDB"))
    Check 'clear keeps other settings' ((OtherSettings) -eq $baseline)
    Check 'clear keeps Claude Code sessions' (Test-Path "$data\claude-code-sessions\keep.txt")
    Check 'signed-out state detected' (-not (Test-LiveSignedIn $data))

    Set-Live 'B'
    $b = Save-LiveAsAccount $data $home_ 'Personal'
    Check 'save B adds a second entry' (@(Get-Accounts $home_).Count -eq 2)

    Restore-AuthSnapshot $data (Get-SnapDir $home_ $a.id)
    $l = Live
    Check 'restore A brings back tokens' ($l.tok -eq 'TOKV2-A' -and $l.uuid -eq 'uuid-A')
    Check 'restore A brings back cookies and storage' ($l.cookie -eq 'web-A' -and $l.ls -eq 'web-A')
    Check 'restore keeps other settings' ((OtherSettings) -eq $baseline)

    # Claude refreshes A's token while A is active. Saving A again must keep the new token without a duplicate entry.
    $c = Read-JsonFile "$data\config.json"; $c['oauth:tokenCacheV2'] = 'TOKV2-A-refreshed'; Write-JsonFile "$data\config.json" $c
    [void](Save-LiveAsAccount $data $home_ $null)
    Check 'saving A again updates it in place' (@(Get-Accounts $home_).Count -eq 2 -and (@(Get-Accounts $home_) | Where-Object id -eq $a.id).name -eq 'Work')

    Restore-AuthSnapshot $data (Get-SnapDir $home_ $b.id)
    Check 'restore B' ((Live).tok -eq 'TOKV2-B' -and (Live).cookie -eq 'web-B')
    Restore-AuthSnapshot $data (Get-SnapDir $home_ $a.id)
    Check 'back to A has the refreshed token' ((Live).tok -eq 'TOKV2-A-refreshed')

    Save-SafetyBackup $data $home_
    Check 'safety backup written' (@(Get-ChildItem "$home_\backups" -Directory).Count -eq 1)
    Check 'no leftover staging folders' (-not (Get-ChildItem "$home_\accounts" -Directory | Where-Object Name -like '*.new'))

    $missing = $false; try { Restore-AuthSnapshot $data (Join-Path $root 'nope') } catch { $missing = $true }
    Check 'restoring a missing account fails safely' ($missing -and (Live).tok -eq 'TOKV2-A-refreshed')

    # ---------- ChatGPT ----------
    $codex = Join-Path $root 'codex'
    New-Item -ItemType Directory $codex -Force | Out-Null
    function New-FakeJwt($claims) {
        $p = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(((New-JsonSerializer).Serialize($claims)))).TrimEnd('=').Replace('+', '-').Replace('/', '_')
        "eyJhbGciOiJub25lIn0.$p.sig"
    }
    function Set-GptLive($email, $plan, $acct, $refresh) {
        $jwt = New-FakeJwt @{ email = $email; 'https://api.openai.com/auth' = @{ chatgpt_plan_type = $plan; chatgpt_user_id = "user-$email"; chatgpt_account_id = $acct } }
        Write-JsonFile "$codex\auth.json" @{ auth_mode = 'chatgpt'; OPENAI_API_KEY = $null; tokens = @{ id_token = $jwt; access_token = 'at'; refresh_token = $refresh; account_id = $acct }; last_refresh = 'now' }
    }
    function GptRefresh { (Read-JsonFile "$codex\auth.json")['tokens']['refresh_token'] }

    Set-GptLive 'me@example.com' 'plus' 'acct-1' 'rt-me-1'
    $who = Get-ChatGptIdentity "$codex\auth.json"
    Check 'ChatGPT identity read from token' ($who.label -eq 'me@example.com (plus)')

    $g1 = Save-ChatGptLive $codex $home_
    Check 'ChatGPT save names the account by email and plan' ($g1.name -eq 'me@example.com (plus)' -and @(Get-ChatGptAccounts $home_).Count -eq 1)
    Check 'ChatGPT active account detected' ((Get-ActiveChatGptAccount $codex $home_).id -eq $g1.id)

    Clear-ChatGptAuth $codex
    Check 'ChatGPT clear signs out' (-not (Test-Path "$codex\auth.json") -and -not (Get-ChatGptIdentity "$codex\auth.json"))

    Set-GptLive 'work@example.com' 'team' 'acct-2' 'rt-work-1'
    $g2 = Save-ChatGptLive $codex $home_
    Check 'second ChatGPT account added' (@(Get-ChatGptAccounts $home_).Count -eq 2)

    # Same email in a different workspace is a different account.
    Set-GptLive 'me@example.com' 'team' 'acct-3' 'rt-me-team'
    $g3 = Save-ChatGptLive $codex $home_
    Check 'same email, other workspace saved separately' (@(Get-ChatGptAccounts $home_).Count -eq 3 -and $g3.id -ne $g1.id)

    Restore-ChatGptAccount $codex $home_ $g1.id
    Check 'ChatGPT restore brings back account 1' ((GptRefresh) -eq 'rt-me-1' -and (Get-ActiveChatGptAccount $codex $home_).id -eq $g1.id)

    # The app rotates the refresh token; saving again must keep the new one, without a duplicate.
    Set-GptLive 'me@example.com' 'plus' 'acct-1' 'rt-me-2'
    [void](Save-ChatGptLive $codex $home_)
    Restore-ChatGptAccount $codex $home_ $g2.id
    Restore-ChatGptAccount $codex $home_ $g1.id
    Check 'rotated ChatGPT token kept, no duplicate' ((GptRefresh) -eq 'rt-me-2' -and @(Get-ChatGptAccounts $home_).Count -eq 3)

    Save-ChatGptBackup $codex $home_
    Check 'ChatGPT backup written' (@(Get-ChildItem "$home_\backups\chatgpt" -File).Count -eq 1)

    $missing = $false; try { Restore-ChatGptAccount $codex $home_ 'nope' } catch { $missing = $true }
    Check 'restoring a missing ChatGPT account fails safely' ($missing -and (GptRefresh) -eq 'rt-me-2')

    Check 'Claude data untouched by ChatGPT steps' ((Live).tok -eq 'TOKV2-A-refreshed')
    # ---------- Antigravity ----------
    # A throwaway Credential Manager entry, so the real "gemini:antigravity" is never touched.
    $env:ANTIGRAVITY_CRED_TARGET = 'cas-test:' + [guid]::NewGuid().ToString('N')
    function Set-AgLive($email, $refresh) {
        $json = (New-JsonSerializer).Serialize(@{ token = @{ access_token = "ya29.fake-$refresh"; token_type = 'Bearer'; refresh_token = $refresh; expiry = 'later'; expires_in = 3599 }; auth_method = 'consumer'; id_token_email = $email; writer_id = 'test' })
        [AgCred]::Write($env:ANTIGRAVITY_CRED_TARGET, 'antigravity', [Text.Encoding]::UTF8.GetBytes($json))
    }
    function AgRefresh {
        $c = Read-AntigravityCred
        if (-not $c) { return $null }
        (New-JsonSerializer).DeserializeObject([Text.Encoding]::UTF8.GetString($c.secret))['token']['refresh_token']
    }

    Check 'Antigravity: nobody signed in without a credential' (-not (Get-AntigravityIdentity))

    Set-AgLive 'me@example.com' 'rt-me-1'
    Check 'Antigravity identity read from the credential' ((Get-AntigravityIdentity).label -eq 'me@example.com')

    $a1 = Save-AntigravityLive $home_
    Check 'Antigravity save names the account by email' ($a1.name -eq 'me@example.com' -and @(Get-AntigravityAccounts $home_).Count -eq 1)
    Check 'Antigravity active account detected' ((Get-ActiveAntigravityAccount $home_).id -eq $a1.id)
    $raw = [IO.File]::ReadAllBytes((Get-AntigravitySnapFile $home_ $a1.id))
    Check 'Antigravity saved copy is encrypted' (-not ([Text.Encoding]::UTF8.GetString($raw)).Contains('rt-me-1'))

    Clear-AntigravityAuth
    Check 'Antigravity clear signs out' (-not (Read-AntigravityCred) -and -not (Get-AntigravityIdentity))
    Clear-AntigravityAuth
    Check 'Antigravity clear twice is harmless' (-not (Read-AntigravityCred))

    Set-AgLive 'work@example.com' 'rt-work-1'
    $a2 = Save-AntigravityLive $home_
    Check 'second Antigravity account added' (@(Get-AntigravityAccounts $home_).Count -eq 2 -and $a2.id -ne $a1.id)

    Restore-AntigravityAccount $home_ $a1.id
    Check 'Antigravity restore brings back account 1' ((AgRefresh) -eq 'rt-me-1' -and (Get-ActiveAntigravityAccount $home_).id -eq $a1.id)
    Check 'Antigravity restore keeps the user name' ((Read-AntigravityCred).user -eq 'antigravity')

    Set-AgLive 'ME@example.com' 'rt-me-2'
    [void](Save-AntigravityLive $home_)
    Restore-AntigravityAccount $home_ $a2.id
    Restore-AntigravityAccount $home_ $a1.id
    Check 'newer Antigravity token kept, email case makes no duplicate' ((AgRefresh) -eq 'rt-me-2' -and @(Get-AntigravityAccounts $home_).Count -eq 2)

    Save-AntigravityBackup $home_
    Check 'Antigravity backup written' (@(Get-ChildItem "$home_\backups\antigravity" -File).Count -eq 1)

    $missing = $false; try { Restore-AntigravityAccount $home_ 'nope' } catch { $missing = $true }
    Check 'restoring a missing Antigravity account fails safely' ($missing -and (AgRefresh) -eq 'rt-me-2')

    Check 'Claude data untouched by Antigravity steps' ((Live).tok -eq 'TOKV2-A-refreshed')
} finally {
    if ($env:ANTIGRAVITY_CRED_TARGET -like 'cas-test:*') { try { [void][AgCred]::Delete($env:ANTIGRAVITY_CRED_TARGET) } catch {} }
    Remove-Item $root -Recurse -Force -ErrorAction SilentlyContinue
}

"`n$fail failed"
if ($fail) { exit 1 }
