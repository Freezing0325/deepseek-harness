# local/update-dsh.ps1 -- one-command updater for the local dsh checkout.
#
# Defaults to the official npm "latest" channel, finds the newest commit on
# origin/master whose package.json carries that version, rebases the local
# commits onto it, upgrades the profile dependencies, installs, builds,
# runs local/doctor.ps1, pushes the fork, and restarts dsh.
#
# Run it from an EXTERNAL terminal (not from inside dsh):
#   update-dsh.cmd                         # latest channel, full update
#   update-dsh.cmd -Check                  # only show target and current state
#   update-dsh.cmd -Channel next           # use npm dist-tag next
#   update-dsh.cmd -Version 0.3.0-rc.5     # exact version
#   update-dsh.cmd -NoPush -NoRestart
#
# Plugin policy: optional third-party bundles that reject the target runtime
# are disabled in their profile automatically (backup kept, notice printed).
# The TUI interface bundle itself cannot be disabled without removing the UI,
# so it is tried with an exact-version compatibility exemption and reported.
#
# ASCII only on purpose: Windows PowerShell 5.1 must not misread UTF-8 as GBK.

[CmdletBinding()]
param(
  [ValidateSet('latest', 'next', 'alpha')]
  [string]$Channel = 'latest',
  [string]$Version = '',
  [switch]$Check,
  [switch]$Yes,
  # Accepted for old command lines; automatic plugin handling is now the default.
  [switch]$AllowIncompatiblePlugins,
  [switch]$NoPush,
  [switch]$NoRestart
)

$ErrorActionPreference = 'Stop'
$RepoRoot = Split-Path -Parent $PSScriptRoot
$DshHome = if ($env:DSH_HOME) { $env:DSH_HOME } else { Join-Path $env:USERPROFILE '.dsh' }
$ProfilesRoot = Join-Path $DshHome 'profiles'
$Registry = 'https://registry.npmmirror.com'
$Stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$script:Failed = $false

function Say([string]$Text) { Write-Host "`n== $Text" -ForegroundColor Cyan }
function Ok([string]$Text) { Write-Host "   ok   $Text" -ForegroundColor Green }
function Note([string]$Text) { Write-Host "   ..   $Text" -ForegroundColor Yellow }
function Warn([string]$Text) { Write-Host "   WARN $Text" -ForegroundColor Yellow }
function Bad([string]$Text) { Write-Host "   FAIL $Text" -ForegroundColor Red }
function Fail([string]$Text) { Bad $Text; Write-Host 'Update aborted.' -ForegroundColor Red; exit 1 }

function Invoke-Git {
  param([string[]]$GitArgs)
  $out = & git -C $RepoRoot @GitArgs 2>&1
  $code = $LASTEXITCODE
  return [pscustomobject]@{ Code = $code; Text = (($out | Out-String).Trim()) }
}

# ---------------------------------------------------------------------------
# Minimal SemVer range check for Node engines and plugin peer requirements.
# ---------------------------------------------------------------------------
function ConvertTo-SemVer([string]$Text) {
  if (-not $Text) { return $null }
  $m = [regex]::Match($Text.Trim(), '^v?(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?$')
  if (-not $m.Success) { return $null }
  return [pscustomobject]@{
    Major = [int]$m.Groups[1].Value
    Minor = [int]$m.Groups[2].Value
    Patch = [int]$m.Groups[3].Value
    Pre = $m.Groups[4].Value
  }
}

function Compare-Pre([string]$A, [string]$B) {
  if ($A -eq $B) { return 0 }
  if (-not $A) { return 1 }
  if (-not $B) { return -1 }
  $as = $A -split '\.'
  $bs = $B -split '\.'
  $n = [Math]::Max($as.Count, $bs.Count)
  for ($i = 0; $i -lt $n; $i++) {
    if ($i -ge $as.Count) { return -1 }
    if ($i -ge $bs.Count) { return 1 }
    $x = $as[$i]; $y = $bs[$i]
    $xn = $x -match '^\d+$'; $yn = $y -match '^\d+$'
    if ($xn -and $yn) {
      $d = [int]$x - [int]$y
      if ($d -ne 0) { if ($d -lt 0) { return -1 } else { return 1 } }
    } elseif ($xn -and -not $yn) {
      return -1
    } elseif (-not $xn -and $yn) {
      return 1
    } else {
      $d = [string]::CompareOrdinal($x, $y)
      if ($d -ne 0) { if ($d -lt 0) { return -1 } else { return 1 } }
    }
  }
  return 0
}

function Compare-SemVer {
  param($A, $B)
  foreach ($k in 'Major', 'Minor', 'Patch') {
    if ($A.$k -ne $B.$k) { if ($A.$k -lt $B.$k) { return -1 } else { return 1 } }
  }
  return (Compare-Pre -A $A.Pre -B $B.Pre)
}

function Test-SemVerRange([string]$Ver, [string]$Range) {
  $v = ConvertTo-SemVer $Ver
  if (-not $v -or -not $Range) { return $false }
  foreach ($alt in ($Range -split '\|\|')) {
    $r = $alt.Trim()
    if ($r -eq '') { continue }
    if ($r -eq '*' -or $r -eq 'x') { return $true }
    if ($r -notmatch '^(\^|~|>=|<=|>|<|=)?\s*(.+)$') { continue }
    $op = $Matches[1]
    $raw = $Matches[2].Trim()
    $base = ConvertTo-SemVer $raw
    if (-not $base) { continue }
    $cmp = Compare-SemVer -A $v -B $base
    switch ($op) {
      '' { if ($cmp -eq 0) { return $true } }
      '=' { if ($cmp -eq 0) { return $true } }
      '>=' { if ($cmp -ge 0) { return $true } }
      '>' { if ($cmp -gt 0) { return $true } }
      '<=' { if ($cmp -le 0) { return $true } }
      '<' { if ($cmp -lt 0) { return $true } }
      '^' {
        if ($base.Major -gt 0) {
          $upper = [pscustomobject]@{ Major = $base.Major + 1; Minor = 0; Patch = 0; Pre = '0' }
        } elseif ($base.Minor -gt 0) {
          $upper = [pscustomobject]@{ Major = 0; Minor = $base.Minor + 1; Patch = 0; Pre = '0' }
        } else {
          $upper = [pscustomobject]@{ Major = 0; Minor = 0; Patch = $base.Patch + 1; Pre = '0' }
        }
        if ($cmp -ge 0 -and (Compare-SemVer -A $v -B $upper) -lt 0) { return $true }
      }
      '~' {
        $upper = [pscustomobject]@{ Major = $base.Major; Minor = $base.Minor + 1; Patch = 0; Pre = '0' }
        if ($cmp -ge 0 -and (Compare-SemVer -A $v -B $upper) -lt 0) { return $true }
      }
    }
  }
  return $false
}

# ---------------------------------------------------------------------------
# Logging + safety guards
# ---------------------------------------------------------------------------
try { Start-Transcript -LiteralPath (Join-Path $DshHome 'update-last.log') -Force | Out-Null } catch { }

Say 'dsh one-command update'
Write-Host "   tree: $RepoRoot"
Write-Host "   dsh home: $DshHome"

# Refuse to run inside dsh: pnpm install would remove the running host's
# node_modules and the session (including this process tree) would break.
$insideDsh = $false
try {
  $cur = $PID
  $seen = @{}
  while ($cur -and $cur -ne 0 -and -not $seen.ContainsKey($cur)) {
    $seen[$cur] = $true
    $p = Get-CimInstance Win32_Process -Filter "ProcessId=$cur" -ErrorAction SilentlyContinue
    if (-not $p) { break }
    $cl = ([string]$p.CommandLine).Replace('/', '\')
    if ($cl -match 'apps\\cli\\(lib\\bin\.js|src\\bin\.ts)' -or
        $cl -match 'dsh-tui\\bin\\dsh-tui\.js' -or
        $cl -match '@deepseek-harness-tui\\dsh-tui\\lib\\bundle') {
      $insideDsh = $true
      break
    }
    $cur = $p.ParentProcessId
  }
} catch { }
if ($insideDsh -and -not $Check) {
  Fail 'This script is running INSIDE a dsh session. Close dsh and run update-dsh.cmd from an external terminal (PowerShell/cmd/Explorer).'
}

if (-not (Test-Path (Join-Path $RepoRoot '.git'))) { Fail "$RepoRoot is not a git checkout" }
if (-not (Test-Path $ProfilesRoot)) { Fail "missing profile root: $ProfilesRoot" }

# ---------------------------------------------------------------------------
# Resolve target version and commit
# ---------------------------------------------------------------------------
Say 'resolving target version'
$headBefore = (Invoke-Git @('rev-parse', 'HEAD')).Text
$branch = (Invoke-Git @('rev-parse', '--abbrev-ref', 'HEAD')).Text
if (-not $branch) { Fail 'cannot read current git branch' }

if (-not $Version) {
  $npmOut = & npm view "@deepseek-ai/dsh@$Channel" version --json 2>$null
  if ($LASTEXITCODE -ne 0 -or -not $npmOut) { Fail "npm view @deepseek-ai/dsh@$Channel failed - check network/npm registry" }
  $Version = (($npmOut | Out-String).Trim()).Trim('"')
}
$Version = $Version -replace '^(dsh-)?v', ''
if ($Version -notmatch '^\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?$') { Fail "invalid target version: $Version" }
Ok "target version: $Version (channel: $Channel)"

Write-Host '   fetching origin and fork...'
$fetchOut = & git -C $RepoRoot fetch origin --tags --prune 2>&1
if ($LASTEXITCODE -ne 0) {
  $fetchOut | Select-Object -Last 5 | ForEach-Object { Write-Host "   $_" }
  Fail 'git fetch origin failed - is Clash/proxy running on 127.0.0.1:7897?'
}
Ok 'origin fetched'
$mineFetched = $false
& git -C $RepoRoot fetch mine --prune --quiet 2>$null
if ($LASTEXITCODE -eq 0) { $mineFetched = $true } else { Warn 'git fetch mine failed; push/doctor fork sync will be skipped or warned' }

$targetCommit = $null
$commits = @(& git -C $RepoRoot rev-list --first-parent -n 800 origin/master)
foreach ($c in $commits) {
  $res = Invoke-Git @('show', "${c}:package.json")
  if ($res.Code -ne 0) { continue }
  try { $pkg = $res.Text | ConvertFrom-Json } catch { continue }
  if ($pkg.version -eq $Version) { $targetCommit = $c; break }
}
if (-not $targetCommit) {
  $tagRes = Invoke-Git @('rev-parse', '--verify', "refs/tags/dsh-v$Version^{commit}")
  if ($tagRes.Code -eq 0) { $targetCommit = $tagRes.Text }
}
if (-not $targetCommit) { Fail "no origin/master commit or dsh-v$Version tag carries package version $Version" }
$targetShort = $targetCommit.Substring(0, [Math]::Min(10, $targetCommit.Length))
$targetSubject = (& git -C $RepoRoot log -1 --format='%ci %s' $targetCommit | Out-String).Trim()
Ok "target commit: $targetShort ($targetSubject)"

$currentVersion = (Get-Content (Join-Path $RepoRoot 'package.json') -Raw | ConvertFrom-Json).version
$isAncestor = (Invoke-Git @('merge-base', '--is-ancestor', $targetCommit, 'HEAD')).Code -eq 0
$behind = & git -C $RepoRoot rev-list --count "HEAD..$targetCommit" 2>$null
$localCommits = @(& git -C $RepoRoot log --oneline "$targetCommit..HEAD" 2>$null)
Write-Host "   current source version: $currentVersion (HEAD $((& git -C $RepoRoot rev-parse --short HEAD | Out-String).Trim()))"
Write-Host "   commits between HEAD and target: $behind"
if ($isAncestor -and $currentVersion -eq $Version) {
  Ok 'source already includes the target version'
} else {
  Write-Host "   local commits to replay: $($localCommits.Count)"
  $localCommits | Select-Object -First 10 | ForEach-Object { Write-Host "     $_" }
}

# Check and safe-force-push plan before any change.
$remoteRef = $null
if ($mineFetched) {
  $rr = Invoke-Git @('rev-parse', '--verify', "refs/remotes/mine/$branch")
  if ($rr.Code -eq 0) { $remoteRef = $rr.Text }
}

# ---------------------------------------------------------------------------
# Preconditions
# ---------------------------------------------------------------------------
Say 'preconditions'
$dirty = (Invoke-Git @('status', '--porcelain')).Text
if ($dirty) {
  $dirty -split "`n" | Select-Object -First 20 | ForEach-Object { Write-Host "   $_" }
  if ($Check) { Warn 'working tree is not clean (a real update will refuse until it is committed or stashed)' }
  else { Fail 'working tree is not clean - commit or stash changes first (or ask the assistant to sort them)' }
} else {
  Ok 'working tree is clean'
}

foreach ($state in 'rebase-merge', 'rebase-apply', 'MERGE_HEAD', 'CHERRY_PICK_HEAD') {
  if (Test-Path (Join-Path $RepoRoot ".git\$state")) {
    if ($Check) { Warn "git operation in progress: $state" }
    else { Fail "git operation in progress: $state - finish or abort it first" }
  }
}

$node = (Invoke-Git @('show', "${targetCommit}:package.json")).Text | ConvertFrom-Json
$nodeCur = ((& node -v) -replace '^v', '').Trim()
if ($node.engines -and $node.engines.node) {
  if (-not (Test-SemVerRange -Ver $nodeCur -Range $node.engines.node)) {
    Fail "Node $nodeCur does not satisfy target engines.node $($node.engines.node). Upgrade Node first."
  }
  Ok "Node $nodeCur satisfies $($node.engines.node)"
}
if ($node.packageManager -and $node.packageManager -match '^pnpm@(.+)$') {
  $needPnpm = $Matches[1]
  $pnpmCur = ((& pnpm -v 2>$null) | Select-Object -First 1)
  if (-not $pnpmCur -or $pnpmCur.Trim() -ne $needPnpm) {
    Fail "pnpm $pnpmCur does not match target packageManager pnpm@$needPnpm"
  }
  Ok "pnpm $pnpmCur matches target"
}

$profileDirs = @(Get-ChildItem -LiteralPath $ProfilesRoot -Directory -ErrorAction SilentlyContinue |
  Where-Object { $_.Name -ne 'node_modules' -and (Test-Path (Join-Path $_.FullName 'package.json')) })
if ($profileDirs.Count -eq 0) { Fail "no installed profiles under $ProfilesRoot" }
Ok ("profiles: " + (($profileDirs | ForEach-Object { $_.Name }) -join ', '))

# Compatibility of third-party profile bundles against the target runtime.
function Get-IncompatibleBundles([string]$TargetVersion) {
  $issues = @()
  foreach ($dir in $profileDirs) {
    $manifest = Get-Content -LiteralPath (Join-Path $dir.FullName 'package.json') -Raw | ConvertFrom-Json
    $bundles = @()
    if ($manifest.dsh -and $manifest.dsh.profile -and $manifest.dsh.profile.bundles) { $bundles = @($manifest.dsh.profile.bundles) }
    foreach ($bundleName in $bundles) {
      $bundleDir = Join-Path $dir.FullName "node_modules\$($bundleName.Replace('/', '\'))"
      $bundlePkgPath = Join-Path $bundleDir 'package.json'
      if (-not (Test-Path -LiteralPath $bundlePkgPath)) { continue } # official bundle supplied by installation
      $bm = Get-Content -LiteralPath $bundlePkgPath -Raw | ConvertFrom-Json
      $unmet = @()
      if ($bm.engines -and $bm.engines.dsh) {
        if (-not (Test-SemVerRange -Ver $TargetVersion -Range ([string]$bm.engines.dsh))) { $unmet += "engines.dsh=$($bm.engines.dsh)" }
      } elseif ($bm.peerDependencies) {
        foreach ($peer in $bm.peerDependencies.PSObject.Properties) {
          if ($peer.Name -eq '@deepseek-ai/dsh' -or $peer.Name -like '@deepseek-ai/dsh-*') {
            if (-not (Test-SemVerRange -Ver $TargetVersion -Range ([string]$peer.Value))) { $unmet += $peer.Name }
          }
        }
      }
      if ($unmet.Count -gt 0) {
        $issues += [pscustomobject]@{
          Profile = $dir.Name
          Bundle = [string]$bm.name
          Key = "$($bm.name)@$($bm.version)"
          Unmet = @($unmet)
        }
      }
    }
  }
  return $issues
}

$incompat = @(Get-IncompatibleBundles -TargetVersion $Version)
$tuiBundle = '@deepseek-harness-tui/dsh-tui'
if ($incompat.Count -gt 0) {
  Note 'plugin compatibility check against the target runtime:'
  foreach ($i in $incompat) {
    Write-Host "     $($i.Profile): $($i.Key)"
    $shown = @($i.Unmet | Select-Object -First 4) -join ', '
    $total = @($i.Unmet).Count
    if ($total -gt 4) { $shown += " (+$($total - 4) more)" }
    Write-Host "       unmet peer(s): $shown" -ForegroundColor DarkGray
    if ($i.Bundle -eq $tuiBundle) {
      Warn "$($i.Key) is the TUI interface itself - it cannot be disabled and still show a UI; will try it with an exact-version compatibility exemption"
    } else {
      Warn "$($i.Key) will be disabled automatically in profile $($i.Profile) (backup kept)"
    }
  }
} else {
  Ok 'all external profile bundles accept target runtime'
}

if ($Check) {
  Say 'check only (-Check) - nothing changed'
  try { Stop-Transcript | Out-Null } catch { }
  exit 0
}

# ---------------------------------------------------------------------------
# Git backup + rebase
# ---------------------------------------------------------------------------
$backupName = $null
if ($isAncestor -and $currentVersion -eq $Version) {
  Say 'source tree already at target - skipping rebase'
} else {
  if ($isAncestor) { Fail "HEAD includes $Version commits but package.json says $currentVersion; branch is not a clean target line" }
  $backupName = "backup/pre-update-$Stamp"
  & git -C $RepoRoot branch $backupName $headBefore | Out-Null
  if ($LASTEXITCODE -ne 0) { Fail "cannot create backup branch $backupName" }
  Ok "backup branch: $backupName ($($headBefore.Substring(0, 8)))"

  Say "rebase local commits onto target $targetShort"
  & git -C $RepoRoot rebase $targetCommit
  if ($LASTEXITCODE -ne 0) {
    $conflicts = (Invoke-Git @('diff', '--name-only', '--diff-filter=U')).Text
    if ($conflicts) { Write-Host '   conflicting files:'; $conflicts -split "`n" | ForEach-Object { Write-Host "     $_" } }
    & git -C $RepoRoot rebase --abort 2>$null | Out-Null
    Fail "rebase conflicted; update was aborted and the old branch was restored. Resolve manually with the assistant, or try an older target."
  }
  $replayed = @(& git -C $RepoRoot log --oneline "$targetCommit..HEAD")
  if ($replayed.Count -eq 0) { Warn 'no local commits remain after rebase - check whether local patches were dropped upstream' }
  else { Ok "replayed $($replayed.Count) local commit(s):"; $replayed | Select-Object -First 10 | ForEach-Object { Write-Host "     $_" } }
}

# ---------------------------------------------------------------------------
# Stop processes that use this checkout
# ---------------------------------------------------------------------------
function Get-DshProcesses {
  $result = @()
  $treeNorm = $RepoRoot.Replace('/', '\').ToLowerInvariant()
  $profileNorm = (Join-Path $DshHome 'profiles\dsh-tui').Replace('/', '\').ToLowerInvariant()
  $all = Get-CimInstance Win32_Process -Filter "Name='node.exe'" -ErrorAction SilentlyContinue
  foreach ($p in $all) {
    $cl = ([string]$p.CommandLine).Replace('/', '\').ToLowerInvariant()
    if (-not $cl) { continue }
    if ($cl.Contains($treeNorm) -and ($cl -match 'apps\\cli\\(lib\\bin\.js|src\\bin\.ts)' -or $cl -match 'subprocess-local\\lib\\runner\.js')) { $result += $p; continue }
    if ($cl.Contains($profileNorm) -and ($cl -match 'dsh-tui\.js' -or $cl -match 'host-entry\.js' -or $cl -match '@deepseek-harness-tui\\dsh-tui')) { $result += $p; continue }
  }
  return $result
}

Say 'stopping running dsh processes for this checkout'
$running = @(Get-DshProcesses)
if ($running.Count -eq 0) {
  Ok 'no running dsh node process found'
  & deepseek stop 2>$null | Out-Null
} else {
  foreach ($p in $running) {
    $cmd = [string]$p.CommandLine
    if ($cmd.Length -gt 120) { $cmd = $cmd.Substring(0, 120) + '...' }
    Write-Host "   stopping PID $($p.ProcessId): $cmd"
  }
  if (-not $Yes) {
    Write-Host '   closing them in 5 seconds (Ctrl+C cancels)...' -ForegroundColor Yellow
    Start-Sleep -Seconds 5
  }
  foreach ($p in $running) { & taskkill /F /T /PID $p.ProcessId 2>$null | Out-Null }
  & deepseek stop 2>$null | Out-Null
  Start-Sleep -Seconds 2
  $still = @(Get-DshProcesses)
  if ($still.Count -gt 0) {
    $still | ForEach-Object { Write-Host "   still running: PID $($_.ProcessId) $($_.CommandLine)" }
    Fail 'some dsh processes are still running; close them manually and rerun'
  }
  Ok 'all dsh processes for this checkout stopped'
}

# ---------------------------------------------------------------------------
# Root dependency install + clean build
# ---------------------------------------------------------------------------
Say 'installing root dependencies (pnpm install --frozen-lockfile)'
$oldCi = $env:CI
$env:CI = '1'
$tmpDir = Join-Path $DshHome 'update-tmp'
New-Item -ItemType Directory -Force -Path $tmpDir | Out-Null
$oldTemp = $env:TEMP; $oldTmp = $env:TMP
$env:TEMP = $tmpDir; $env:TMP = $tmpDir
try {
  Push-Location $RepoRoot
  try {
    & cmd /d /s /c "pnpm install --frozen-lockfile --registry=$Registry < NUL"
    if ($LASTEXITCODE -ne 0) { Fail 'pnpm install failed in the source tree - fix the network/registry issue and rerun' }
    Ok 'root dependencies installed'

    Say 'cleaning old build artifacts'
    & cmd /d /s /c "pnpm run clean"
    if ($LASTEXITCODE -ne 0) { Fail 'pnpm run clean failed' }
    Ok 'old artifacts cleaned'

    Get-Process esbuild -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Say 'building dsh (pnpm run build - can take tens of minutes)'
    & cmd /d /s /c "pnpm run build"
    if ($LASTEXITCODE -ne 0) {
      Fail "pnpm run build failed. Restore with: git reset --hard $backupName, then rerun the old deepseek launcher; see logs above."
    }
    Ok 'build completed'
  } finally {
    Pop-Location
  }
} finally {
  $env:TEMP = $oldTemp; $env:TMP = $oldTmp
  if ($null -eq $oldCi) { Remove-Item Env:CI -ErrorAction SilentlyContinue } else { $env:CI = $oldCi }
  Remove-Item -Recurse -Force $tmpDir -ErrorAction SilentlyContinue
}

$cliBin = Join-Path $RepoRoot 'apps\cli\lib\bin.js'
if (-not (Test-Path $cliBin)) { Fail "build finished but $cliBin is missing" }
if (-not (Test-Path (Join-Path $RepoRoot 'apps\web\dist\index.html'))) { Fail 'build finished but apps/web/dist/index.html is missing' }
Ok 'build artifacts present'

# ---------------------------------------------------------------------------
# Profile update: pin dsh-settings to the target version, install, exemptions
# ---------------------------------------------------------------------------
function Write-TextWithBackup([string]$Path, [string]$Text, [string]$Reason) {
  $old = if (Test-Path -LiteralPath $Path) { [IO.File]::ReadAllText($Path) } else { $null }
  if ($null -ne $old -and $old -eq $Text) { return $false }
  if ($null -ne $old) {
    $bak = "$Path.bak-$Reason-$Stamp"
    Copy-Item -LiteralPath $Path -Destination $bak
    Note "backup: $bak"
  }
  [IO.File]::WriteAllText($Path, $Text, (New-Object Text.UTF8Encoding($false)))
  return $true
}

function Add-CompatibilityExemption([string]$ProfileDir, [string]$Key, [string]$RuntimeVersion) {
  $path = Join-Path $ProfileDir 'compatibility.json'
  $map = [ordered]@{}
  if (Test-Path -LiteralPath $path) {
    $raw = [IO.File]::ReadAllText($path)
    if ($raw.Trim()) {
      try {
        $obj = $raw | ConvertFrom-Json
        foreach ($prop in $obj.PSObject.Properties) { $map[$prop.Name] = @($prop.Value) }
      } catch { Fail "cannot parse $path - fix it before updating" }
    }
  }
  $list = @()
  if ($map.Contains($Key)) { $list = @($map[$Key]) }
  if ($list -notcontains $RuntimeVersion) { $list += $RuntimeVersion }
  $map[$Key] = $list
  $json = ($map | ConvertTo-Json -Depth 10) + "`n"
  # ConvertTo-Json can render a one-element array as a scalar in Windows PowerShell.
  $obj = $json | ConvertFrom-Json
  foreach ($k in $map.Keys) { $obj.$k = @($map[$k]) }
  $json = ($obj | ConvertTo-Json -Depth 10) + "`n"
  if (Write-TextWithBackup $path $json 'compat') { Ok "exemption written: $path -> $Key @ $RuntimeVersion" }
  else { Ok "exemption already present: $Key @ $RuntimeVersion" }
}

function Disable-IncompatibleBundle([string]$ProfileDir, [string]$ProfileName, [string]$BundleName, [string]$BundleKey, [string]$RuntimeVersion, [string]$Reason) {
  $pkgPath = Join-Path $ProfileDir 'package.json'
  $manifest = Get-Content -LiteralPath $pkgPath -Raw | ConvertFrom-Json
  $bundles = @($manifest.dsh.profile.bundles)
  if ($bundles -notcontains $BundleName) { return $false }
  $remaining = @($bundles | Where-Object { $_ -ne $BundleName })
  $manifest.dsh.profile.bundles = $remaining
  $json = ($manifest | ConvertTo-Json -Depth 100) + "`n"
  if (-not (Write-TextWithBackup $pkgPath $json 'plugin-disabled')) { return $false }
  $line = "$(Get-Date -Format o) profile=$ProfileName bundle=$BundleKey runtime=$RuntimeVersion reason=$Reason"
  Add-Content -LiteralPath (Join-Path $DshHome 'plugin-autodisable.log') -Value $line -Encoding UTF8
  Warn "DISABLED plugin $BundleKey in profile $ProfileName because it does not accept dsh $RuntimeVersion; backup kept, see ~/.dsh/plugin-autodisable.log"
  return $true
}

Say 'updating profiles and installing profile dependencies'
foreach ($dir in $profileDirs) {
  $pkgPath = Join-Path $dir.FullName 'package.json'
  $raw = [IO.File]::ReadAllText($pkgPath)
  $updated = $raw
  if ($updated -match '"@deepseek-ai/dsh-settings"\s*:') {
    $updated = [regex]::Replace($updated, '("@deepseek-ai/dsh-settings"\s*:\s*")[^"]+(")', { param($m) $m.Groups[1].Value + $Version + $m.Groups[2].Value })
  }
  if ($updated -ne $raw) {
    if (Write-TextWithBackup $pkgPath $updated 'profile') { Ok "pinned dsh-settings@$Version in $($dir.Name)/package.json" }
  }
  $wsPath = Join-Path $dir.FullName 'pnpm-workspace.yaml'
  if (Test-Path -LiteralPath $wsPath) {
    $ws = [IO.File]::ReadAllText($wsPath)
    $ws2 = [regex]::Replace($ws, '@deepseek-ai/dsh-settings@[0-9A-Za-z.-]+', "@deepseek-ai/dsh-settings@$Version")
    if ($ws2 -ne $ws) {
      if (Write-TextWithBackup $wsPath $ws2 'profile') { Ok "updated dsh-settings release-age entry in $($dir.Name)/pnpm-workspace.yaml" }
    }
  }
  foreach ($issue in @($incompat | Where-Object { $_.Profile -eq $dir.Name })) {
    if ($issue.Bundle -eq $tuiBundle) {
      Add-CompatibilityExemption -ProfileDir $dir.FullName -Key $issue.Key -RuntimeVersion $Version
      Note "trying TUI interface plugin $($issue.Key) on dsh $Version (exact-version exemption; if the new TUI window fails, use deepseek web or ask to roll back)"
    } else {
      [void](Disable-IncompatibleBundle -ProfileDir $dir.FullName -ProfileName $dir.Name -BundleName $issue.Bundle -BundleKey $issue.Key -RuntimeVersion $Version -Reason 'peer-or-engine-range')
    }
  }
}

foreach ($dir in $profileDirs) {
  Note "pnpm install in profile $($dir.Name)"
  $oldCi = $env:CI
  $env:CI = '1'
  Push-Location $dir.FullName
  try {
    & cmd /d /s /c "pnpm install --no-frozen-lockfile --registry=$Registry --config.minimumReleaseAge=0 < NUL"
    if ($LASTEXITCODE -ne 0) { Fail "pnpm install failed in profile $($dir.FullName)" }
  } finally {
    Pop-Location
    if ($null -eq $oldCi) { Remove-Item Env:CI -ErrorAction SilentlyContinue } else { $env:CI = $oldCi }
  }
  Ok "profile $($dir.Name) dependencies installed"
}

# Verify the pinned settings service and the TUI package versions.
$tuiProfile = Join-Path $ProfilesRoot 'dsh-tui'
$webProfile = Join-Path $ProfilesRoot 'web'
function Get-PkgVersion([string]$Path) {
  if (-not (Test-Path -LiteralPath $Path)) { return $null }
  try { return (Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json).version } catch { return $null }
}
if (Test-Path (Join-Path $webProfile 'package.json')) {
  $webPkg = Get-Content -LiteralPath (Join-Path $webProfile 'package.json') -Raw | ConvertFrom-Json
  if ($webPkg.dependencies.'@deepseek-ai/dsh-settings' -and $webPkg.dependencies.'@deepseek-ai/dsh-settings' -ne $Version) {
    Fail "web profile did not pin @deepseek-ai/dsh-settings to $Version"
  }
  if ($webPkg.dependencies.'@deepseek-ai/dsh-settings') {
    $installedSettings = Get-PkgVersion (Join-Path $webProfile 'node_modules\@deepseek-ai\dsh-settings\package.json')
    if ($installedSettings -ne $Version) { Fail "web profile installed dsh-settings is $installedSettings, expected $Version" }
    Ok "web profile dsh-settings@$installedSettings"
  }
}
foreach ($name in 'web', 'dsh-tui') {
  $pdir = Join-Path $ProfilesRoot $name
  $pp = Join-Path $pdir 'package.json'
  if (-not (Test-Path -LiteralPath $pp)) { continue }
  $pkg = Get-Content -LiteralPath $pp -Raw | ConvertFrom-Json
  $depRange = $pkg.dependencies.'@deepseek-harness-tui/dsh-tui'
  if ($depRange) {
    $installedTui = Get-PkgVersion (Join-Path $pdir 'node_modules\@deepseek-harness-tui\dsh-tui\package.json')
    $needTui = ($depRange -replace '^[\^~>=<\s]+', '').Trim()
    if ($installedTui -ne $needTui) { Fail "$name profile installed dsh-tui is $installedTui, expected $needTui" }
    Ok "$name profile dsh-tui@$installedTui"
    $globalTui = Get-PkgVersion (Join-Path $env:APPDATA 'npm\node_modules\@deepseek-harness-tui\dsh-tui\package.json')
    if ($globalTui -ne $needTui) {
      Note "aligning global dsh-tui: $globalTui -> $needTui"
      & npm i -g --legacy-peer-deps --no-fund --no-audit --registry=$Registry "@deepseek-harness-tui/dsh-tui@$needTui"
      if ($LASTEXITCODE -ne 0) { Fail "failed to install global @deepseek-harness-tui/dsh-tui@$needTui" }
      $globalTui = Get-PkgVersion (Join-Path $env:APPDATA 'npm\node_modules\@deepseek-harness-tui\dsh-tui\package.json')
      if ($globalTui -ne $needTui) { Fail "global dsh-tui is still $globalTui, expected $needTui" }
    }
    Ok "global dsh-tui@$globalTui"
  }
}

# ---------------------------------------------------------------------------
# Record build baseline for the launcher's ensure-dsh-build helper, then doctor
# ---------------------------------------------------------------------------
$buildHelper = Join-Path $DshHome 'bin\ensure-dsh-build.mjs'
if (Test-Path $buildHelper) {
  & node $buildHelper $RepoRoot 2>$null | Out-Null
  if ($LASTEXITCODE -eq 0) { Ok 'launcher auto-build baseline updated' }
}

Say 'running local doctor'
$psExe = if (Get-Command pwsh -ErrorAction SilentlyContinue) { 'pwsh' } else { 'powershell' }
& $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'doctor.ps1')
if ($LASTEXITCODE -ne 0) { Fail 'doctor reported FAIL - fix the issue above before restarting dsh' }
Ok 'doctor passed'

Say 'pushing the updated branch to fork (best effort)'
if ($NoPush) {
  Note 'skipped (-NoPush)'
} elseif (-not $mineFetched -or -not $remoteRef) {
  Warn 'skipped: fork remote is unavailable'
} else {
  $safe = $false
  if ($remoteRef -eq $headBefore -or $remoteRef -eq $targetCommit) { $safe = $true }
  if ($backupName) {
    $b = (Invoke-Git @('rev-parse', "refs/heads/$backupName")).Text
    if ($b -eq $remoteRef) { $safe = $true }
  }
  $backupHeads = @(& git -C $RepoRoot for-each-ref --format='%(objectname)' 'refs/heads/backup/pre-update-*' 'refs/heads/backup/pre-*')
  if ($backupHeads -contains $remoteRef) { $safe = $true }
  $headNow = (Invoke-Git @('rev-parse', 'HEAD')).Text
  if ($remoteRef -eq $headNow) { $safe = $true; Ok 'fork already at local HEAD' }
  if ($safe -and $remoteRef -ne $headNow) {
    $pushOut = & git -C $RepoRoot push --force-with-lease "mine" "HEAD:refs/heads/$branch" 2>&1
    if ($LASTEXITCODE -eq 0) { Ok "pushed $branch to mine (force-with-lease)" }
    else { Warn 'push failed (not fatal); last output:'; $pushOut | Select-Object -Last 5 | ForEach-Object { Write-Host "     $_" } }
  } elseif (-not $safe) {
    Warn "fork has commits that are not a known pre-update backup; automatic push skipped to avoid overwriting another machine's work"
  }
}

Say 'update complete'
Write-Host "   source: $Version at $((Invoke-Git @('rev-parse', '--short', 'HEAD')).Text)"
if ($backupName) { Write-Host "   rollback branch: $backupName" }
if ($NoRestart) {
  Note 'skipped restart (-NoRestart) - run deepseek to launch'
} else {
  Note 'starting a fresh dsh window...'
  Start-Process -FilePath $env:ComSpec -ArgumentList '/k', 'deepseek' -WorkingDirectory $RepoRoot
}
try { Stop-Transcript | Out-Null } catch { }
exit 0
