# Tests for ClaudeAccountSwitcher.Core.ps1 against a fake Claude data folder.
# Never reads or changes your real Claude data.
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
} finally {
    Remove-Item $root -Recurse -Force -ErrorAction SilentlyContinue
}

"`n$fail failed"
if ($fail) { exit 1 }
