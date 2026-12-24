# local/doctor.ps1 -- verify the local dsh checkout and profiles after an update.
#
#   pwsh -NoProfile -File local\doctor.ps1            full check (runs A9 spec)
#   pwsh -NoProfile -File local\doctor.ps1 -Quick     skip the A9 spec test
#
# Exit 0 when there is no FAIL (WARN is reported but does not block); exit 1 on FAIL.
# ASCII only so Windows PowerShell 5.1 reads it correctly.

[CmdletBinding()]
param([switch]$Quick)

$ErrorActionPreference = 'Continue'
$RepoRoot = Split-Path -Parent $PSScriptRoot
$DshHome = if ($env:DSH_HOME) { $env:DSH_HOME } else { Join-Path $env:USERPROFILE '.dsh' }
$ProfilesRoot = Join-Path $DshHome 'profiles'
$Results = @()

function Add-Check {
  param([string]$Kind, [string]$Name, [string]$Status, [string]$Detail)
  $script:Results += [pscustomobject]@{ Kind = $Kind; Name = $Name; Status = $Status; Detail = $Detail }
}
function Section([string]$Text) { Write-Host "`n== $Text" -ForegroundColor Cyan }
function Get-JsonFile([string]$Path) {
  if (-not (Test-Path -LiteralPath $Path)) { return $null }
  try { return (Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json) } catch { return $null }
}
function Get-PkgVersion([string]$Path) {
  $m = Get-JsonFile $Path
  if ($m) { return $m.version }
  return $null
}
function Normalize-Path([string]$Path) { return $Path.Replace('/', '\').TrimEnd('\').ToLowerInvariant() }

Write-Host "`ndsh local doctor" -ForegroundColor White
Write-Host "repo: $RepoRoot" -ForegroundColor DarkGray

# ---------------------------------------------------------------------------
Section '1/4  git state and fork drift'
$branch = ((& git -C $RepoRoot rev-parse --abbrev-ref HEAD 2>$null) | Out-String).Trim()
if (-not $branch) { Add-Check 'git' 'current branch' 'FAIL' 'git rev-parse failed'; $branch = 'my-custom-020' }
$rootPkg = Get-JsonFile (Join-Path $RepoRoot 'package.json')
$version = if ($rootPkg) { $rootPkg.version } else { $null }
if ($version) { Add-Check 'git' 'source version' 'OK' "$version on $branch" }
else { Add-Check 'git' 'source version' 'FAIL' 'package.json has no version' }

$dirty = ((& git -C $RepoRoot status --porcelain 2>$null) | Out-String).Trim()
if ($dirty) {
  $n = @($dirty -split "`n").Count
  Add-Check 'git' 'working tree' 'FAIL' "$n uncommitted change(s); commit/stash or restore them"
} else {
  Add-Check 'git' 'working tree' 'OK' 'clean'
}
$inProgress = @()
foreach ($s in 'rebase-merge', 'rebase-apply', 'MERGE_HEAD', 'CHERRY_PICK_HEAD') {
  if (Test-Path (Join-Path $RepoRoot ".git\$s")) { $inProgress += $s }
}
if ($inProgress.Count) { Add-Check 'git' 'unfinished git operation' 'FAIL' ($inProgress -join ', ') }
else { Add-Check 'git' 'no unfinished git operation' 'OK' 'clean state' }

& git -C $RepoRoot fetch mine --quiet 2>$null
if ($LASTEXITCODE -ne 0) {
  Add-Check 'fork' 'git fetch mine' 'WARN' 'fetch failed (proxy offline?); fork sync unknown'
} else {
  $counts = ((& git -C $RepoRoot rev-list --left-right --count "$branch...mine/$branch" 2>$null) | Out-String).Trim()
  if ($LASTEXITCODE -eq 0 -and $counts) {
    $parts = $counts -split '\s+'
    $ahead = [int]$parts[0]; $behind = [int]$parts[1]
    if ($ahead -eq 0 -and $behind -eq 0) { Add-Check 'fork' "local $branch matches mine/$branch" 'OK' '0 ahead, 0 behind' }
    elseif ($behind -eq 0) { Add-Check 'fork' 'local commits not pushed to fork' 'WARN' "$ahead ahead; run: git push mine $branch" }
    elseif ($ahead -eq 0) { Add-Check 'fork' 'local branch behind fork' 'WARN' "$behind behind; another machine may have pushed" }
    else { Add-Check 'fork' 'local and fork diverged' 'WARN' "$ahead ahead, $behind behind; if this is a rewritten branch confirm before force push" }
  } else {
    Add-Check 'fork' 'compare with fork' 'FAIL' "cannot read mine/$branch"
  }
}

# ---------------------------------------------------------------------------
Section '2/4  A9 source patch probe'
if ($Quick) {
  Add-Check 'A9' 'convert.spec.ts' 'SKIP' 'skipped by -Quick'
} else {
  $spec = 'packages/llm/llm-pi-ai/tests/convert.spec.ts'
  if (-not (Test-Path (Join-Path $RepoRoot $spec))) {
    Add-Check 'A9' 'spec file present' 'FAIL' "$spec is missing"
  } else {
    $oldNodeEnv = $env:NODE_ENV
    $env:NODE_ENV = 'test'
    Push-Location $RepoRoot
    try {
      $out = (& cmd /d /s /c "pnpm vitest run $spec 2>&1" | Out-String)
      $code = $LASTEXITCODE
    } finally {
      Pop-Location
      if ($null -eq $oldNodeEnv) { Remove-Item Env:NODE_ENV -ErrorAction SilentlyContinue } else { $env:NODE_ENV = $oldNodeEnv }
    }
    $clean = [regex]::Replace($out, ([char]27) + '\[[0-9;]*[A-Za-z]', '')
    if ($code -eq 0) {
      $line = ($clean -split "`r?`n" | Where-Object { $_ -match 'Tests\s' } | Select-Object -Last 1)
      Add-Check 'A9' 'convert.spec.ts' 'OK' ($(if ($line) { $line.Trim() } else { 'passed' }))
    } else {
      Add-Check 'A9' 'convert.spec.ts' 'FAIL' 'A9 probe failed - the bodiless-400 context-overflow patch may be broken'
      ($clean -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -Last 12) | ForEach-Object { Write-Host "     $_" -ForegroundColor DarkGray }
    }
  }
}

# ---------------------------------------------------------------------------
Section '3/4  build artifacts, pointers and launcher'
$cliBin = Join-Path $RepoRoot 'apps\cli\lib\bin.js'
$webIndex = Join-Path $RepoRoot 'apps\web\dist\index.html'
if (Test-Path $cliBin) { Add-Check 'build' 'CLI artifact apps/cli/lib/bin.js' 'OK' 'present' }
else { Add-Check 'build' 'CLI artifact' 'FAIL' 'apps/cli/lib/bin.js missing - run the build' }
if (Test-Path $webIndex) { Add-Check 'build' 'Web artifact apps/web/dist/index.html' 'OK' 'present' }
else { Add-Check 'build' 'Web artifact' 'FAIL' 'apps/web/dist/index.html missing - run the build' }

if (Test-Path $cliBin) {
  $cliVer = ((& node $cliBin --version 2>$null) | Out-String).Trim()
  $firstVer = ($cliVer -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -First 1)
  if ($firstVer -and $version -and $firstVer.Trim() -eq $version) { Add-Check 'build' 'built CLI reports source version' 'OK' $firstVer.Trim() }
  else { Add-Check 'build' 'built CLI version' 'FAIL' "reported '$firstVer', source package.json is '$version'" }
}

$treePointer = Join-Path $DshHome 'tree.txt'
if (Test-Path $treePointer) {
  $treeVal = ((Get-Content -LiteralPath $treePointer -Raw) -replace "`r?`n", '').Trim()
  if ((Normalize-Path $treeVal) -eq (Normalize-Path $RepoRoot)) { Add-Check 'pointer' '~/.dsh/tree.txt' 'OK' $treeVal }
  else { Add-Check 'pointer' '~/.dsh/tree.txt' 'FAIL' "points to '$treeVal', expected '$RepoRoot'" }
} else { Add-Check 'pointer' '~/.dsh/tree.txt' 'FAIL' 'missing' }

$profilePointer = Join-Path $RepoRoot '.dsh-profile'
if (Test-Path $profilePointer) {
  $profVal = ((Get-Content -LiteralPath $profilePointer -Raw) -replace "`r?`n", '').Trim()
  if ($profVal -and (Test-Path (Join-Path $ProfilesRoot "$profVal\package.json"))) { Add-Check 'pointer' '.dsh-profile' 'OK' $profVal }
  else { Add-Check 'pointer' '.dsh-profile' 'FAIL' "names '$profVal' which has no profile package.json" }
} else {
  Add-Check 'pointer' '.dsh-profile' 'WARN' 'missing; launcher falls back to profile web'
}

$binDir = Join-Path $DshHome 'bin'
$launcherExe = Join-Path $binDir 'deepseek.exe'
$launcherCmd = Join-Path $binDir 'deepseek.cmd'
$customCmd = Join-Path $DshHome 'custom.cmd'
$lprobs = @()
if (-not (Test-Path $launcherExe)) { $lprobs += 'deepseek.exe missing' }
if (-not (Test-Path $customCmd)) { $lprobs += 'custom.cmd missing' } else {
  $ct = [IO.File]::ReadAllText($customCmd)
  if ($ct -notmatch 'ensure-dsh-build\.mjs') { $lprobs += 'custom.cmd does not call ensure-dsh-build.mjs' }
  if ($ct -notmatch 'dsh-profile') { $lprobs += 'custom.cmd lost the profile-pointer logic' }
}
if (-not (Test-Path $launcherCmd)) { $lprobs += 'deepseek.cmd missing' } else {
  $bytes = [IO.File]::ReadAllBytes($launcherCmd)
  $text = [Text.Encoding]::GetEncoding(936).GetString($bytes)
  if ($text -notmatch '--no-open') { $lprobs += 'deepseek.cmd lost --no-open' }
  if ($text -notmatch 'web-url\.log|web\.out\.log') { $lprobs += 'deepseek.cmd lost token-log handling' }
  if (-not ($bytes -contains 13)) { $lprobs += 'deepseek.cmd is not CRLF' }
}
if ($lprobs.Count -eq 0) { Add-Check 'launcher' 'deepseek launcher + custom.cmd' 'OK' 'exe, --no-open, token log, CRLF, auto-build hook present' }
else { Add-Check 'launcher' 'launcher drift' 'FAIL' (($lprobs -join '; ') + ' - repair ~/.dsh/bin from a known-good backup') }

# ---------------------------------------------------------------------------
Section '4/4  profiles, external references and plugin compatibility'
$profileNames = @('web', 'dsh-tui')
$globalTuiVersion = Get-PkgVersion (Join-Path $env:APPDATA 'npm\node_modules\@deepseek-harness-tui\dsh-tui\package.json')
foreach ($name in $profileNames) {
  $pdir = Join-Path $ProfilesRoot $name
  $pkgPath = Join-Path $pdir 'package.json'
  $pkg = Get-JsonFile $pkgPath
  if (-not $pkg) {
    Add-Check 'profile' "$name profile" 'FAIL' "missing or invalid $pkgPath"
    continue
  }
  Add-Check 'profile' "$name profile exists" 'OK' $pdir

  if ($pkg.dependencies) {
    $settingsSpec = $pkg.dependencies.'@deepseek-ai/dsh-settings'
    if ($settingsSpec) {
      $installedSettings = Get-PkgVersion (Join-Path $pdir 'node_modules\@deepseek-ai\dsh-settings\package.json')
      if ($settingsSpec -eq $version -and $installedSettings -eq $version) {
        Add-Check 'profile' "$name dsh-settings pin" 'OK' "$installedSettings matches host"
      } else {
        Add-Check 'profile' "$name dsh-settings pin" 'FAIL' "declared $settingsSpec, installed $installedSettings, host $version"
      }
    }
    $tuiSpec = $pkg.dependencies.'@deepseek-harness-tui/dsh-tui'
    if ($tuiSpec) {
      $needTui = ($tuiSpec -replace '^[\^~>=<\s]+', '').Trim()
      $installedTui = Get-PkgVersion (Join-Path $pdir 'node_modules\@deepseek-harness-tui\dsh-tui\package.json')
      if ($installedTui -eq $needTui) { Add-Check 'profile' "$name dsh-tui" 'OK' $installedTui }
      else { Add-Check 'profile' "$name dsh-tui" 'FAIL' "declared $tuiSpec, installed $installedTui" }
    }
    foreach ($dep in $pkg.dependencies.PSObject.Properties) {
      if ($dep.Value -is [string] -and $dep.Value -match '^file:(.+)$') {
        $fileRef = $Matches[1]
        if (-not (Test-Path -LiteralPath $fileRef)) { Add-Check 'profile' "$name local dependency" 'FAIL' "$($dep.Name) -> $fileRef missing" }
      }
    }
  }
  if ($globalTuiVersion -and ($pkg.dependencies.'@deepseek-harness-tui/dsh-tui')) {
    $needTui = (($pkg.dependencies.'@deepseek-harness-tui/dsh-tui') -replace '^[\^~>=<\s]+', '').Trim()
    if ($globalTuiVersion -eq $needTui) { Add-Check 'profile' 'global dsh-tui version' 'OK' $globalTuiVersion }
    else { Add-Check 'profile' 'global dsh-tui version' 'FAIL' "$globalTuiVersion does not match profile version $needTui" }
  }

  # External file:// references inside cordis.patch.yml (absolute paths differ per machine).
  $patchPath = Join-Path $pdir 'cordis.patch.yml'
  if (Test-Path -LiteralPath $patchPath) {
    $text = [IO.File]::ReadAllText($patchPath)
    $badRefs = @(); $refCount = 0
    foreach ($m in [regex]::Matches($text, "file:///([^'`"\s\)]+)")) {
      $refCount++
      $decoded = ([Uri]::UnescapeDataString($m.Groups[1].Value)) -replace '/', '\'
      if (-not (Test-Path -LiteralPath $decoded)) { $badRefs += $decoded }
    }
    if ($badRefs.Count -eq 0) { Add-Check 'profile' "$name file:// references" 'OK' "$refCount checked, all reachable" }
    else { Add-Check 'profile' "$name file:// references" 'FAIL' ("missing: " + ($badRefs -join '; ')) }
  }

  # Let the built runtime load the profile and verify no bundle is skipped.
  if (Test-Path $cliBin) {
    $dump = (& node $cliBin --profile $name --dump-config 2>&1 | Out-String)
    $code = $LASTEXITCODE
    $skipped = @([regex]::Matches($dump, 'skipping profile bundle "([^"]+)"') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
    if ($code -ne 0) { Add-Check 'profile' "$name runtime load" 'FAIL' "dsh --profile $name --dump-config exited $code" }
    elseif ($skipped.Count -gt 0) { Add-Check 'profile' "$name runtime load" 'FAIL' ("skipped bundle(s): " + ($skipped -join ', ') + " - update the plugin or grant a compatibility exemption") }
    elseif ($dump -match 'plugin tree failed to load|did not activate') { Add-Check 'profile' "$name runtime load" 'FAIL' 'load errors in --dump-config output' }
    else { Add-Check 'profile' "$name runtime load" 'OK' 'all bundles and the patch layer loaded' }
  }
}

# ---------------------------------------------------------------------------
Section 'result'
$ok = 0; $warn = 0; $fail = 0; $skip = 0
foreach ($r in $Results) {
  $color = 'Gray'
  switch ($r.Status) {
    'OK' { $color = 'Green'; $ok++ }
    'WARN' { $color = 'Yellow'; $warn++ }
    'FAIL' { $color = 'Red'; $fail++ }
    'SKIP' { $color = 'DarkGray'; $skip++ }
  }
  Write-Host ("[{0,-4}] {1,-8} {2}" -f $r.Status, $r.Kind, $r.Name) -ForegroundColor $color
  if ($r.Detail) { Write-Host ("              {0}" -f $r.Detail) -ForegroundColor DarkGray }
}
Write-Host ''
Write-Host ("summary: OK {0} / WARN {1} / FAIL {2} / SKIP {3}" -f $ok, $warn, $fail, $skip) -ForegroundColor White
if ($fail -gt 0) {
  Write-Host 'RESULT: FAIL - fix the FAIL lines above.' -ForegroundColor Red
  exit 1
}
if ($warn -gt 0) {
  Write-Host 'RESULT: PASS with warnings.' -ForegroundColor Yellow
  exit 0
}
Write-Host 'RESULT: PASS' -ForegroundColor Green
exit 0
