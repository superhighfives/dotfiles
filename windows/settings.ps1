# Restore or capture the Windows app settings listed in windows\settings.psd1.
#
# Usage, from WSL: winsetup restore / winsetup capture. Or from PowerShell
# (no admin needed):
#   powershell -ExecutionPolicy Bypass -File windows\settings.ps1 restore
#   powershell -ExecutionPolicy Bypass -File windows\settings.ps1 capture
#
# restore copies repo files onto Windows and backs up each file it replaces.
# install.ps1 runs it. Quit the apps first, because some apps write their
# settings again on exit.
# capture copies Windows files into the repo. Review and commit them from WSL.
#
# This must run on Windows PowerShell 5.1, so do not use PowerShell 7 syntax.

param(
  [Parameter(Mandatory)]
  [ValidateSet('restore', 'capture')]
  [string]$Action
)

$DotfilesDir = Split-Path -Parent $PSScriptRoot
$Config = Import-PowerShellDataFile (Join-Path $PSScriptRoot 'settings.psd1')

# The repo is public. Do not capture a file that looks like it holds a secret.
$SecretPattern = '(sk-ant-[\w-]{10,}|cfut_\w{10,}|gh[pousr]_\w{20,}|AKIA[0-9A-Z]{16}|xox[abpr]-[\w-]{10,}|-----BEGIN [A-Z ]*PRIVATE KEY|"(token|password|secret|api_?key|access_?key)"\s*:\s*"[^"]{12,}")'

function Write-Step($msg) { Write-Host "`n-> $msg" -ForegroundColor Yellow }
function Write-Ok($msg)   { Write-Host "  [ok] $msg" -ForegroundColor Green }
function Write-Info($msg) { Write-Host "  [i] $msg" -ForegroundColor Cyan }
function Write-Fail($msg) { Write-Host "  [x] $msg" -ForegroundColor Red }

# Emit one { Repo; Windows } pair per file in an entry. For a folder, restore
# lists the files in the repo and capture lists the files on Windows.
function Get-FilePairs($app) {
  $repo = Join-Path $DotfilesDir $app.Repo
  $win = [Environment]::ExpandEnvironmentVariables($app.Windows)
  if (-not $app.Include) {
    [pscustomobject]@{ Repo = $repo; Windows = $win }
    return
  }
  if ($Action -eq 'restore') { $root = $repo } else { $root = $win }
  if (-not (Test-Path -LiteralPath $root)) { return }
  $root = (Get-Item -LiteralPath $root).FullName
  foreach ($file in Get-ChildItem -Path $root -Recurse -File -Include $app.Include) {
    $rel = $file.FullName.Substring($root.Length).TrimStart('\', '/')
    # Exclude patterns (wildcards allowed) match any folder or the file name.
    $parts = @($rel -split '[\\/]')
    $skip = foreach ($pattern in $app.Exclude) { $parts | Where-Object { $_ -like $pattern } }
    if ($skip) { continue }
    [pscustomobject]@{ Repo = Join-Path $repo $rel; Windows = Join-Path $win $rel }
  }
}

function Test-SameFile($a, $b) {
  (Test-Path -LiteralPath $b) -and
    ((Get-FileHash -LiteralPath $a).Hash -eq (Get-FileHash -LiteralPath $b).Hash)
}

$copied = 0
foreach ($app in $Config.Apps) {
  Write-Step $app.Name
  $seed = $app.Mode -eq 'Seed'
  if ($seed -and $Action -eq 'capture') {
    Write-Info 'Restore only (Mode = Seed) - skipped'
    continue
  }
  $pairs = @(Get-FilePairs $app)
  if ($pairs.Count -eq 0) {
    Write-Info "Nothing to $Action yet"
    continue
  }
  foreach ($pair in $pairs) {
    if ($Action -eq 'restore') { $from = $pair.Repo; $to = $pair.Windows }
    else { $from = $pair.Windows; $to = $pair.Repo }

    if (-not (Test-Path -LiteralPath $from)) {
      Write-Info "$from not found - skipped"
      continue
    }
    if ($seed -and (Test-Path -LiteralPath $to)) {
      Write-Ok "$to already exists - left unchanged"
      continue
    }
    if (Test-SameFile $from $to) {
      Write-Ok "$to is up to date"
      continue
    }
    if ($Action -eq 'capture' -and (Select-String -LiteralPath $from -Pattern $SecretPattern -Quiet)) {
      Write-Fail "$from looks like it holds a secret - not captured"
      continue
    }
    if ($Action -eq 'restore' -and (Test-Path -LiteralPath $to)) {
      $backup = "$to.bak-$(Get-Date -Format yyyyMMddHHmmss)"
      Copy-Item -LiteralPath $to -Destination $backup
      Write-Info "Backed up $to to $backup"
    }
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $to) | Out-Null
    Copy-Item -LiteralPath $from -Destination $to -Force
    Write-Ok "Copied to $to"
    $copied++
  }
}

Write-Host "`n$copied file(s) copied."
if ($Action -eq 'capture' -and $copied -gt 0) {
  Write-Host 'Review and commit them from WSL: cd ~/Development/dotfiles && git status'
}
