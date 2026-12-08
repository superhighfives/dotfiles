# Windows-side companion to install.sh.
#
# On Windows, the dev environment (zsh, Homebrew, mise, CLI tools, dotfiles)
# lives in WSL and is set up by install.sh. This script handles the native
# Windows half: GUI apps via winget (the Windows equivalent of the Brewfile
# casks) and app settings, which Windows apps keep in their own folders
# rather than ~/.config (see settings.psd1).
#
# Usage, from WSL: winsetup [install] [-SkipPersonal]. Or from PowerShell
# (no admin needed - winget prompts for UAC per app):
#   powershell -ExecutionPolicy Bypass -File windows\install.ps1 [-SkipPersonal]
#
# Safe to run repeatedly: installed apps are skipped, and existing app
# settings are backed up before being replaced.

param(
  [switch]$SkipPersonal,
  [switch]$SkipApps,                      # only do the settings and WSL steps
  [string]$WslUser = 'superhighfives'     # created if WSL's default user is root
)

$DotfilesDir = Split-Path -Parent $PSScriptRoot

function Write-Step($msg)    { Write-Host "`n-> $msg" -ForegroundColor Yellow }
function Write-Ok($msg)      { Write-Host "  [ok] $msg" -ForegroundColor Green }
function Write-Info($msg)    { Write-Host "  [i] $msg" -ForegroundColor Cyan }
function Write-Fail($msg)    { Write-Host "  [x] $msg" -ForegroundColor Red }

# Apps: "Id|Source". Mirrors the Brewfile casks where a Windows build exists.
# Store apps use their Microsoft Store product ID with the msstore source.
$CoreApps = @(
  'AgileBits.1Password|winget'
  'AprilNEA.OpenLogi|winget'            # instead of Logi Options+
  'Discord.Discord|winget'
  'Figma.Figma|winget'
  'Google.Chrome|winget'
  'Google.CloudSDK|winget'
  'Microsoft.PowerToys|winget'          # launcher (Command Palette), window tools
  'Microsoft.WindowsTerminal|winget'    # terminal (Ghostty has no Windows build)
  'Obsidian.Obsidian|winget'
  '9PFXXSHC64H3|msstore'                # Raycast
  'ZedIndustries.Zed|winget'
)

$PersonalApps = @(
  'Anthropic.Claude|winget'
  '9NKSQGP7F2NH|msstore'                # WhatsApp
  'calibre.calibre|winget'
  'Fork.Fork|winget'
  'Tailscale.Tailscale|winget'
  'Cyanfish.NAPS2|winget'
)

function Install-App($entry) {
  $id, $source = $entry -split '\|'
  winget list --id $id --exact --source $source --accept-source-agreements --disable-interactivity | Out-Null
  if ($LASTEXITCODE -eq 0) {
    Write-Ok "$id already installed"
    return
  }
  Write-Info "Installing $id..."
  winget install --id $id --exact --source $source --accept-package-agreements --accept-source-agreements --disable-interactivity
  # winget reports "already installed" / "no newer version" as non-zero codes
  # (0x8A150061, 0x8A15002B) when `list` didn't match the install source.
  $alreadyInstalled = @(-1978335135, -1978335189)
  if ($LASTEXITCODE -eq 0) { Write-Ok "$id installed" }
  elseif ($alreadyInstalled -contains $LASTEXITCODE) { Write-Ok "$id already installed" }
  else { Write-Fail "$id failed (exit $LASTEXITCODE) - skipping" }
}

# Hex (voice dictation) isn't on winget, so use Anomaly's own installer. It
# installs per-user into %APPDATA%\hex and updates itself after that.
function Install-Hex {
  $support = Join-Path $env:APPDATA 'hex'
  if (Test-Path (Join-Path $support 'current-version')) {
    Write-Ok 'Hex already installed'
    return
  }
  Write-Info 'Installing Hex...'
  $script = Join-Path ([System.IO.Path]::GetTempPath()) 'install-hex.ps1'
  try {
    Invoke-WebRequest 'https://anoma.ly/hex/install-windows.ps1' -OutFile $script -UseBasicParsing
    & powershell -ExecutionPolicy Bypass -File $script
    if ($LASTEXITCODE -eq 0) { Write-Ok 'Hex installed' }
    else { Write-Fail "Hex failed (exit $LASTEXITCODE) - skipping" }
  } catch {
    Write-Fail "Hex failed ($($_.Exception.Message)) - skipping"
  } finally {
    Remove-Item $script -ErrorAction SilentlyContinue
  }
}

# Geist Mono (Zed's buffer font) isn't on winget, so take the static TTFs
# from Vercel's latest GitHub release. Installed per-user, like double-clicking
# a font and choosing Install: copy into the user font folder and register it
# under HKCU. No admin needed.
function Install-GeistMono {
  $fontDir = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts'
  $regKey = 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Fonts'
  if (Test-Path (Join-Path $fontDir 'GeistMono-Regular.ttf')) {
    Write-Ok 'Geist Mono already installed'
    return
  }
  Write-Info 'Installing Geist Mono...'
  $tmp = Join-Path ([System.IO.Path]::GetTempPath()) "geist-font-$([guid]::NewGuid())"
  try {
    New-Item -ItemType Directory -Force -Path $tmp | Out-Null
    $release = Invoke-RestMethod 'https://api.github.com/repos/vercel/geist-font/releases/latest' -UseBasicParsing
    $asset = $release.assets | Where-Object { $_.name -like '*.zip' } | Select-Object -First 1
    if (-not $asset) { throw "no zip in release $($release.tag_name)" }
    $zip = Join-Path $tmp 'geist-font.zip'
    Invoke-WebRequest $asset.browser_download_url -OutFile $zip -UseBasicParsing
    Expand-Archive -LiteralPath $zip -DestinationPath $tmp
    # Static weights only: the zip also has variable fonts in a sibling folder.
    $fonts = @(Get-ChildItem -Path $tmp -Recurse -Filter 'GeistMono-*.ttf' |
      Where-Object { $_.Directory.Name -eq 'ttf' })
    if ($fonts.Count -eq 0) { throw 'no Geist Mono TTFs in the zip' }
    New-Item -ItemType Directory -Force -Path $fontDir | Out-Null
    if (-not (Test-Path $regKey)) { New-Item -Path $regKey -Force | Out-Null }
    foreach ($font in $fonts) {
      $dest = Join-Path $fontDir $font.Name
      Copy-Item -LiteralPath $font.FullName -Destination $dest -Force
      New-ItemProperty -Path $regKey -Name "$($font.BaseName) (TrueType)" -Value $dest -PropertyType String -Force | Out-Null
    }
    Write-Ok "Geist Mono $($release.tag_name) installed ($($fonts.Count) fonts) - restart open apps to use it"
  } catch {
    Write-Fail "Geist Mono failed ($($_.Exception.Message)) - skipping"
  } finally {
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
  }
}

# OpenLogi and Logi Options+ both need exclusive HID++ access to the receiver,
# so only one of them can work. Offer to remove Options+ and the older Logi
# Options. No --source: Logitech's own installer also registers these IDs.
function Remove-LogiOptions {
  foreach ($id in 'Logitech.OptionsPlus', 'Logitech.Options') {
    winget list --id $id --exact --accept-source-agreements --disable-interactivity | Out-Null
    if ($LASTEXITCODE -ne 0) {
      Write-Ok "$id not installed"
      continue
    }
    $answer = Read-Host "  $id stops OpenLogi from working. Uninstall it? [Y/n]"
    if ($answer -match '^[nN]') {
      Write-Info "Kept $id - quit it and its background agent before you start OpenLogi"
      continue
    }
    winget uninstall --id $id --exact --disable-interactivity
    if ($LASTEXITCODE -eq 0) { Write-Ok "$id uninstalled" }
    else { Write-Fail "$id uninstall failed (exit $LASTEXITCODE)" }
  }
}

# --- Apps ---
Write-Step 'Installing apps with winget'
if ($SkipApps) {
  Write-Info 'Skipping apps (-SkipApps)'
} elseif (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
  Write-Fail 'winget not found - install "App Installer" from the Microsoft Store and re-run'
  exit 1
} else {
  $CoreApps | ForEach-Object { Install-App $_ }
  Remove-LogiOptions
  Install-Hex
  Install-GeistMono

  if ($SkipPersonal) {
    Write-Info 'Skipping personal apps (-SkipPersonal)'
  } else {
    $PersonalApps | ForEach-Object { Install-App $_ }
  }
}

# --- App settings ---
# Copied rather than linked: Windows links need Developer Mode or admin, and
# links into \\wsl$ paths are unreliable. The list is in settings.psd1. Run
# settings.ps1 capture to copy changes made on Windows back into the repo.
Write-Step 'Restoring app settings'
& (Join-Path $PSScriptRoot 'settings.ps1') restore

# --- WSL user ---
# A distro installed without a first interactive launch (e.g. over SSH) never
# runs the create-a-user step, so it logs in as root - which install.sh refuses
# (Homebrew won't run as root). Offer to create the user and make it the
# default. This never runs `wsl --shutdown`: that stops every distro and
# anything running in them, so it's left for you to do when it's safe.
Write-Step 'Checking WSL'
if (-not (Get-Command wsl.exe -ErrorAction SilentlyContinue)) {
  Write-Info 'WSL not installed - run: wsl --install -d Ubuntu-24.04'
} else {
  $current = (wsl.exe -- whoami | Out-String).Trim()
  if (-not $current) {
    Write-Info 'No WSL distro found - run: wsl --install -d Ubuntu-24.04'
  } elseif ($current -ne 'root') {
    Write-Ok "Default WSL user: $current"
  } elseif ($WslUser -notmatch '^[a-z_][a-z0-9_-]{0,31}$') {
    Write-Fail "'$WslUser' isn't a valid Linux username (lowercase letters, digits, - and _)"
  } else {
    Write-Info "Your default WSL user is root. install.sh needs a regular user."
    $answer = Read-Host "  Create WSL user '$WslUser' and make it the default? [Y/n]"
    if ($answer -match '^[nN]') {
      Write-Info 'Skipped - see the Windows (WSL) section of the README to do it by hand'
    } else {
      wsl.exe -u root -e id -u $WslUser 2>$null | Out-Null
      if ($LASTEXITCODE -eq 0) {
        Write-Ok "User $WslUser already exists"
      } else {
        Write-Info "Creating $WslUser - choose a password (sudo will ask for it)"
        wsl.exe -u root -e adduser $WslUser
      }
      wsl.exe -u root -e id -u $WslUser 2>$null | Out-Null
      if ($LASTEXITCODE -ne 0) {
        Write-Fail "Couldn't create $WslUser"
      } else {
        wsl.exe -u root -e usermod -aG sudo $WslUser
        Write-Ok "$WslUser can use sudo"
        # Append, never overwrite: wsl.conf may hold other sections (e.g.
        # [boot] systemd=true, which Docker needs).
        wsl.exe -u root -e sh -c 'grep -qs ^default= /etc/wsl.conf || printf ''\n[user]\ndefault=%s\n'' $1 >> /etc/wsl.conf' sh $WslUser
        $set = (wsl.exe -u root -e sh -c 'grep ^default= /etc/wsl.conf' | Out-String).Trim()
        if ($set -eq "default=$WslUser") {
          Write-Ok "Default user set in /etc/wsl.conf"
        } else {
          Write-Fail "/etc/wsl.conf already sets a different default ($set) - left unchanged"
        }
        Write-Info 'This takes effect the next time WSL starts. When nothing important is'
        Write-Info 'running in WSL, run `wsl --shutdown`, then reopen Ubuntu and run install.sh.'
      }
    }
  }
}

Write-Host @"

All done.

Manual steps remaining:
  1. Set Windows Terminal's default profile to your WSL distro.

"@
