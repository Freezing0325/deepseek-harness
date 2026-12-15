# local/fix-030.ps1 - migrate the local dsh profiles to the 0.3.0-rc.2 line.
#
# Run after updating the checkout to dsh 0.3.0-rc.2:
#
#   pwsh -NoProfile -File local\fix-030.ps1
#
# What it fixes:
#   - @linxin666/dsh-web-ui-all stopped at 0.3.6 and declares its migration
#     target as @linxin666/dsh-web-all. The 0.4.26 aggregate requires
#     @deepseek-ai/dsh >= 0.3.0-rc.1 and pins its own component versions.
#   - dsh-tui 0.21.3 is the release whose peer range includes 0.3.0-rc.2.
#   - @deepseek-ai/dsh-settings must be pinned to 0.3.0-rc.2 so the profile
#     resolves the same settings service as the host.
#   - dshmarket 1.88.3 declares the 0.3.0 settings peer range.
#
# The script edits only the dsh profiles. It backs up every file it changes and
# keeps unrelated profile dependencies and patch rows intact.

[CmdletBinding()]
param(
  [string]$DshHome = $(if ($env:DSH_HOME) { $env:DSH_HOME } else { Join-Path $env:USERPROFILE '.dsh' }),
  [switch]$SkipInstall,
  [switch]$SkipGlobalTui
)

$ErrorActionPreference = 'Stop'
$tuiVersion = '0.21.3'
$settingsVersion = '0.3.0-rc.2'
$webAllVersion = '0.4.26'
$marketVersion = '1.88.3'
$claudeSdkVersion = '0.3.287'
$registry = 'https://registry.npmmirror.com'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$profiles = Join-Path $DshHome 'profiles'
$templateRoot = Join-Path $PSScriptRoot 'profile'
$failed = $false

function Say ($text) { Write-Host "`n== $text" -ForegroundColor Cyan }
function Ok ($text) { Write-Host "   ok   $text" -ForegroundColor Green }
function Note ($text) { Write-Host "   ..   $text" -ForegroundColor Yellow }
function Bad ($text) { Write-Host "   FAIL $text" -ForegroundColor Red; $script:failed = $true }

function Read-Json ($path) {
  Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
}

function Write-TextIfChanged ($path, $text) {
  $old = if (Test-Path -LiteralPath $path) { Get-Content -LiteralPath $path -Raw } else { $null }
  if ($null -ne $old -and $old -eq $text) { Ok "unchanged: $path"; return }
  if ($null -ne $old) {
    $backup = "$path.bak-fix030-$stamp"
    Copy-Item -LiteralPath $path -Destination $backup
    Note "backup: $backup"
  }
  [IO.File]::WriteAllText($path, $text, (New-Object Text.UTF8Encoding($false)))
  Ok "wrote: $path"
}

function Save-Json ($path, $value) {
  Write-TextIfChanged $path (($value | ConvertTo-Json -Depth 100) + "`n")
}

function Set-Dependency ($manifest, $name, $version) {
  if ($null -eq $manifest.dependencies) {
    $manifest | Add-Member -NotePropertyName dependencies -NotePropertyValue ([pscustomobject]@{}) -Force
  }
  $manifest.dependencies | Add-Member -NotePropertyName $name -NotePropertyValue $version -Force
}

function Remove-Dependency ($manifest, $name) {
  if ($null -ne $manifest.dependencies) {
    $prop = $manifest.dependencies.PSObject.Properties[$name]
    if ($prop) { $manifest.dependencies.PSObject.Properties.Remove($name) }
  }
}

function Copy-Template ($name, $relativeFile) {
  $source = Join-Path (Join-Path $templateRoot $name) $relativeFile
  $target = Join-Path (Join-Path $profiles $name) $relativeFile
  if (-not (Test-Path -LiteralPath $source)) { Bad "missing template: $source"; return }
  $text = Get-Content -LiteralPath $source -Raw
  Write-TextIfChanged $target $text
}

function Install-Profile ($name) {
  $path = Join-Path $profiles $name
  if (-not (Test-Path -LiteralPath (Join-Path $path 'package.json'))) {
    Note "missing profile: $path"
    return $true
  }
  Say "pnpm install in $name"
  $oldCi = $env:CI
  $env:CI = '1'
  Push-Location $path
  try {
    # Some pnpm/postinstall paths can leave an inherited stdin handle open. Feed
    # NUL so a non-interactive run cannot wait forever for a prompt.
    & cmd /d /s /c "pnpm install --no-frozen-lockfile --registry=$registry --config.minimumReleaseAge=0 < NUL" | Out-Host
    $code = $LASTEXITCODE
  } finally {
    Pop-Location
    if ($null -eq $oldCi) { Remove-Item Env:CI -ErrorAction SilentlyContinue } else { $env:CI = $oldCi }
  }
  if ($code -ne 0) { Bad "pnpm install failed in $path"; return $false }
  Ok "$name installed"
  return $true
}

function Get-ManifestVersion ($path) {
  if (-not (Test-Path -LiteralPath $path)) { return $null }
  try { return (Get-Content -LiteralPath $path -Raw | ConvertFrom-Json).version } catch { return $null }
}

Say "checking dsh home"
if (-not (Test-Path -LiteralPath $profiles)) {
  Write-Host "   FAIL missing profile directory: $profiles" -ForegroundColor Red
  exit 1
}
Ok "dsh home: $DshHome"

$webProfile = Join-Path $profiles 'web020'
$tuiProfile = Join-Path $profiles 'dsh-tui'

# --------------------------------------------------------------------------
Say "updating the web020 profile"
if (Test-Path -LiteralPath (Join-Path $webProfile 'package.json')) {
  $pkg = Read-Json (Join-Path $webProfile 'package.json')
  Remove-Dependency $pkg '@linxin666/dsh-web-ui-all'
  Set-Dependency $pkg '@deepseek-harness-tui/dsh-tui' "^$tuiVersion"
  Set-Dependency $pkg '@deepseek-ai/dsh-settings' $settingsVersion
  Set-Dependency $pkg '@linxin666/dsh-web-all' "^$webAllVersion"
  Set-Dependency $pkg 'dshmarket' "^$marketVersion"

  $bundles = @($pkg.dsh.profile.bundles)
  $newBundles = New-Object 'System.Collections.Generic.List[string]'
  foreach ($b in $bundles) {
    $mapped = if ($b -eq '@linxin666/dsh-web-ui-all') { '@linxin666/dsh-web-all' } else { [string]$b }
    if (-not $newBundles.Contains($mapped)) { $newBundles.Add($mapped) }
  }
  if (-not $newBundles.Contains('@linxin666/dsh-web-all')) { $newBundles.Add('@linxin666/dsh-web-all') }
  $pkg.dsh.profile.bundles = @($newBundles)
  Save-Json (Join-Path $webProfile 'package.json') $pkg

  Copy-Template 'web020' 'pnpm-workspace.yaml'
  Copy-Template 'web020' 'cordis.patch.yml'
} else {
  Note "missing web020 profile; skipped"
}

# --------------------------------------------------------------------------
Say "updating the dsh-tui profile"
if (Test-Path -LiteralPath (Join-Path $tuiProfile 'package.json')) {
  $pkg = Read-Json (Join-Path $tuiProfile 'package.json')
  Set-Dependency $pkg '@deepseek-harness-tui/dsh-tui' $tuiVersion
  Set-Dependency $pkg '@anthropic-ai/claude-agent-sdk' $claudeSdkVersion
  Save-Json (Join-Path $tuiProfile 'package.json') $pkg

  $wsPath = Join-Path $tuiProfile 'pnpm-workspace.yaml'
  if (Test-Path -LiteralPath $wsPath) {
    $ws = Get-Content -LiteralPath $wsPath -Raw
    $ws = $ws -replace "@deepseek-harness-tui/dsh-tui@[^\r\n']+", "@deepseek-harness-tui/dsh-tui@$tuiVersion"
    Write-TextIfChanged $wsPath $ws
  } else {
    Copy-Template 'dsh-tui' 'pnpm-workspace.yaml'
  }
} else {
  Note "missing dsh-tui profile; skipped"
}

# --------------------------------------------------------------------------
if (-not $SkipInstall) {
  $webOk = Install-Profile 'web020'
  $tuiOk = Install-Profile 'dsh-tui'
  if (-not $webOk -or -not $tuiOk) { $failed = $true }
}

# --------------------------------------------------------------------------
if (-not $SkipGlobalTui) {
  Say "checking the global TUI launcher"
  $globalManifest = Join-Path $env:APPDATA 'npm\node_modules\@deepseek-harness-tui\dsh-tui\package.json'
  $installed = Get-ManifestVersion $globalManifest
  if ($installed -eq $tuiVersion) {
    Ok "global dsh-tui@$installed"
  } else {
    Note "global dsh-tui is $(if ($installed) { $installed } else { 'missing' }); installing $tuiVersion"
    & npm i -g --legacy-peer-deps --no-fund --no-audit --registry=$registry "@deepseek-harness-tui/dsh-tui@$tuiVersion"
    if ($LASTEXITCODE -ne 0) {
      Bad "global dsh-tui install failed"
    } else {
      Ok "global dsh-tui@$tuiVersion installed"
    }
  }
}

# --------------------------------------------------------------------------
Say "verifying the profile packages"
$expected = @(
  @{ Label = 'global dsh-tui'; Path = (Join-Path $env:APPDATA 'npm\node_modules\@deepseek-harness-tui\dsh-tui\package.json'); Version = $tuiVersion },
  @{ Label = 'dsh-tui profile dsh-tui'; Path = (Join-Path $tuiProfile 'node_modules\@deepseek-harness-tui\dsh-tui\package.json'); Version = $tuiVersion },
  @{ Label = 'web020 dsh-tui'; Path = (Join-Path $webProfile 'node_modules\@deepseek-harness-tui\dsh-tui\package.json'); Version = $tuiVersion },
  @{ Label = 'web020 @deepseek-ai/dsh-settings'; Path = (Join-Path $webProfile 'node_modules\@deepseek-ai\dsh-settings\package.json'); Version = $settingsVersion },
  @{ Label = 'web020 @linxin666/dsh-web-all'; Path = (Join-Path $webProfile 'node_modules\@linxin666\dsh-web-all\package.json'); Version = $webAllVersion },
  @{ Label = 'web020 dsh-client-ui-web-ui-settings'; Path = (Join-Path $webProfile 'node_modules\@linxin666\dsh-client-ui-web-ui-settings\package.json'); Version = $webAllVersion }
)
foreach ($item in $expected) {
  $v = Get-ManifestVersion $item.Path
  if ($v -eq $item.Version) {
    Ok "$($item.Label)@$v"
  } else {
    Bad "$($item.Label) is $(if ($v) { $v } else { 'missing' }), expected $($item.Version)"
  }
}

if ($failed) {
  Say "finished with errors"
  Write-Host 'Review the FAIL lines above, then rerun: pwsh -NoProfile -File local\fix-030.ps1' -ForegroundColor Yellow
  exit 1
}

Say "done"
Write-Host @'
Start the services with:
  deepseek web
  deepseek tui
'@ -ForegroundColor Gray
