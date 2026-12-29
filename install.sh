#!/usr/bin/env bash

# Dotfiles installer for Charlie Gleason (superhighfives)
# Sets up a macOS or Linux/WSL development machine from scratch.
# Safe to run repeatedly (idempotent - checks before installing).
#
# On Windows, run this inside WSL as a regular (non-root) user, then run
# windows/install.ps1 from PowerShell for the native Windows apps.
#
# Usage:
#   bash install.sh [--skip-personal] [--upgrade] 2>&1 | tee ~/install.log
#
# Options:
#   --skip-personal   Skip installing apps from Brewfile.personal
#   --upgrade         Also upgrade Homebrew packages that are already installed
#
# Work-specific config (registries, work git identity, etc) is loaded
# automatically when matching .local overlay files are present on the machine.

set -euo pipefail

# --- Configuration ---
DOTFILES_REPO="https://github.com/superhighfives/dotfiles"
DOTFILES_DIR="${HOME}/Development/dotfiles"
SSH_EMAIL="hi@charliegleason.com"
SKIP_PERSONAL=false
UPGRADE=false

# Mac App Store apps: "Name|ID"
# These are installed interactively via mas, not brew bundle,
# so a failed install doesn't break the whole setup.
MAS_APPS=(
  "Day One|1055511498"
  "Developer|640199958"
  "iA Writer|775737590"
  "Scrobbles for Last.fm|1344679160"
  "TestFlight|899247664"
  "Xcode|497799835"
)

# Claude Code MCP servers: "name|transport|url"
# Registered at user scope so they're available across all projects.
# Idempotent - existing servers are left untouched.
MCP_SERVERS=(
  "sentry|http|https://mcp.sentry.dev/mcp"
)

# Parse arguments
for arg in "$@"; do
  case "$arg" in
    --skip-personal)
      SKIP_PERSONAL=true
      shift
      ;;
    --upgrade)
      UPGRADE=true
      shift
      ;;
  esac
done

# Zed extensions are installed automatically via `auto_install_extensions`
# in .config/zed/settings.json - no list needed here.

# --- Colors ---
if command -v tput &>/dev/null && tput sgr0 &>/dev/null; then
  reset="$(tput sgr0)"
  red="$(tput setaf 1)"
  blue="$(tput setaf 4)"
  green="$(tput setaf 2)"
  yellow="$(tput setaf 3)"
else
  reset="" red="" blue="" green="" yellow=""
fi

# --- Error handling ---
ret=0
trap 'ret=$?; [[ $ret -ne 0 ]] && printf "%s\n" "${red}Setup failed${reset}" >&2; exit $ret' EXIT

# --- Helpers ---
print_success() { printf "%s %b\n" "${green}✔${reset}" "$1"; }
print_error()   { printf "%s %b\n" "${red}✖${reset}" "$1"; }
print_info()    { printf "%s %b\n" "${blue}ⓘ${reset}" "$1"; }
print_step()    { printf "\n%s %b\n" "${yellow}→${reset}" "$1"; }

# Run `brew bundle` with retries. Bottle downloads from ghcr.io occasionally
# fail with transient network errors (e.g. "curl: (35) Send failure: Broken
# pipe"). `brew bundle` is idempotent — already-installed packages are skipped
# with "Using ..." — so retrying only re-attempts what failed.
# Without --upgrade, bundle only installs what is missing. By default it also
# upgrades every outdated entry, which is most of the time a re-run takes.
brew_bundle() {
  local attempt=1 max=3 upgrade_flag="--no-upgrade"
  [[ "${UPGRADE}" == true ]] && upgrade_flag="--upgrade"
  while true; do
    if brew bundle install "${upgrade_flag}" "$@"; then
      return 0
    fi
    if (( attempt >= max )); then
      print_error "brew bundle failed after ${max} attempts"
      return 1
    fi
    print_info "brew bundle failed (attempt ${attempt}/${max}), retrying in $((attempt * 5))s..."
    sleep $((attempt * 5))
    ((attempt++))
  done
}

# --- Banner ---
cat <<EOF
${yellow}
 _           _        _ _       _
(_)_ __  ___| |_ __ _| | |  ___| |__
| | '_ \\/ __| __/ _  | | | / __| '_ \\
| | | | \\__ \\ || (_| | | |_\\__ \\ | | |
|_|_| |_|___/\\__\\__,_|_|_(_)___/_| |_|
${reset}
Sets up a macOS or Linux/WSL development machine.
Safe to run repeatedly (idempotent).
Repository: ${DOTFILES_REPO}
EOF

# --- Environment detection ---
OS=$(uname -s 2>/dev/null)
INTERACTIVE=false
if [[ -t 0 ]]; then
  INTERACTIVE=true
fi

IS_MAC=false
IS_WSL=false
case "${OS}" in
  Darwin) IS_MAC=true ;;
  Linux)
    if grep -qi microsoft /proc/version 2>/dev/null; then
      IS_WSL=true
    fi
    ;;
  *)
    print_error "Unsupported OS: ${OS}. This script supports macOS and Linux (including WSL)."
    exit 1
    ;;
esac

print_info "OS: ${OS} | WSL: ${IS_WSL} | Interactive: ${INTERACTIVE} | Skip personal: ${SKIP_PERSONAL}"

# Homebrew refuses to run as root, and a fresh WSL distro can drop you into
# root if no user was created on first launch. Fail early with the fix.
if [[ "${IS_MAC}" == false && "${EUID}" -eq 0 ]]; then
  print_error "Don't run this as root — Homebrew won't install, and everything would land in /root."
  print_info "Create a user and make it the default, then re-run as that user:"
  print_info "  adduser <name> && usermod -aG sudo <name>"
  print_info "  On WSL, also add 'default=<name>' under a [user] section in /etc/wsl.conf,"
  print_info "  then run 'wsl --shutdown' from Windows and reopen the terminal."
  exit 1
fi

# --- Sudo credentials ---
print_step "Requesting administrator access"
if sudo -v; then
  print_success "Administrator access granted"
else
  print_error "This script requires administrator access (needed by Homebrew and system packages)."
  exit 1
fi

# A preinstalled Xcode can block developer tools until its license is accepted.
# Call its binary directly because xcode-select may still point at the CLT.
XCODEBUILD="/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild"
if [[ "${IS_MAC}" == true && -x "${XCODEBUILD}" ]] && ! "${XCODEBUILD}" -license check &>/dev/null; then
  print_info "Accepting the Xcode license..."
  sudo "${XCODEBUILD}" -license accept
  print_success "Xcode license accepted"
fi

# --- Check connectivity ---
# curl rather than ping: ping's flags differ between macOS and Linux (-t is a
# timeout on macOS but TTL on Linux), and ICMP is sometimes blocked in WSL.
print_step "Checking internet connectivity"
if ! curl -fsS --max-time 10 -o /dev/null https://github.com; then
  print_error "Cannot connect to the Internet"
  exit 1
fi
print_success "Internet reachable"

if [[ "${IS_MAC}" == true ]]; then
  # --- Xcode Command Line Tools ---
  print_step "Checking Xcode Command Line Tools"
  if ! xcode-select -p &>/dev/null; then
    print_info "Installing Xcode Command Line Tools..."
    xcode-select --install
    print_info "Waiting for installation to complete..."
    until xcode-select -p &>/dev/null; do sleep 5; done
    print_success "Xcode Command Line Tools installed"
  else
    print_success "Xcode Command Line Tools already installed"
  fi
else
  # --- System packages (Linux) ---
  # Homebrew's Linux prerequisites, plus zsh (macOS ships it, Ubuntu doesn't)
  # and clang (Blood builds native code with it).
  print_step "Checking system packages"
  APT_PACKAGES=(build-essential procps curl file git zsh unzip clang)
  missing=()
  for pkg in "${APT_PACKAGES[@]}"; do
    dpkg -s "${pkg}" &>/dev/null || missing+=("${pkg}")
  done
  if (( ${#missing[@]} > 0 )); then
    print_info "Installing: ${missing[*]}"
    sudo apt-get update
    sudo apt-get install -y "${missing[@]}"
    print_success "System packages installed"
  else
    print_success "System packages already installed"
  fi

  # Let this user run Docker without sudo, if Docker is installed. Membership
  # in the docker group is root-equivalent; fine on a personal dev machine.
  me="$(id -un)"
  if getent group docker &>/dev/null; then
    if id -nG "${me}" | tr ' ' '\n' | grep -qx docker; then
      print_success "${me} is already in the docker group"
    else
      sudo usermod -aG docker "${me}"
      print_success "Added ${me} to the docker group (takes effect in a new login shell)"
    fi
  fi
fi

# --- Homebrew ---
print_step "Setting up Homebrew"
# Put an existing brew on PATH first. On Linux, shellenv only lives in .zshrc,
# so when this script runs under bash `command -v brew` would miss it and
# reinstall Homebrew on every run.
load_brew_shellenv() {
  local b
  for b in /opt/homebrew/bin/brew /usr/local/bin/brew /home/linuxbrew/.linuxbrew/bin/brew; do
    if [[ -x "${b}" ]]; then
      eval "$("${b}" shellenv)"
      return 0
    fi
  done
  return 1
}
command -v brew &>/dev/null || load_brew_shellenv || true

if ! command -v brew &>/dev/null; then
  print_info "Installing Homebrew..."
  NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
  load_brew_shellenv
  print_success "Homebrew installed"
else
  print_success "Homebrew already installed"
fi

# --- Clone dotfiles (needed for Brewfile) ---
print_step "Setting up dotfiles repository"
if [[ ! -d "${DOTFILES_DIR}" ]]; then
  print_info "Cloning dotfiles..."
  mkdir -p "$(dirname "${DOTFILES_DIR}")"
  git clone "${DOTFILES_REPO}" "${DOTFILES_DIR}"
  print_success "Dotfiles cloned"
else
  print_success "Dotfiles already cloned"
fi

# Point this repo at the tracked hooks dir so the advisory .config drift check
# (.githooks/pre-commit) runs on commit. Repo-local, idempotent.
if [[ -d "${DOTFILES_DIR}/.githooks" ]]; then
  git -C "${DOTFILES_DIR}" config core.hooksPath .githooks
  print_success "Git hooks enabled (.githooks)"
fi

# Commit to this public repo as the personal address, even on a machine whose
# ~/.gitconfig.local sets a work email for every other repo.
git -C "${DOTFILES_DIR}" config user.email hi@charliegleason.com

# --- Refresh Homebrew (--upgrade only) ---
# Upgrades every installed formula and cask, so it is slow on a re-run. A cask
# upgrade removes the old app and moves the new one in. Skip casks marked
# `auto_updates`: those apps (Chrome, Figma, Discord, ...) update themselves.
# A single broken package (e.g. a cask whose files went missing) makes
# `brew upgrade` exit non-zero, so report it rather than abort the install.
if [[ "${UPGRADE}" == true ]]; then
  print_step "Refreshing Homebrew"
  brew update
  if HOMEBREW_NO_UPGRADE_AUTO_UPDATES_CASKS=1 brew upgrade; then
    brew cleanup
    print_success "Homebrew refreshed"
  else
    brew cleanup
    print_error "Some packages failed to upgrade; see the errors above"
  fi
else
  print_info "Skipping Homebrew upgrades (run with --upgrade, or run brew upgrade later)"
fi

# --- Install packages from Brewfile ---
print_step "Installing Homebrew packages"
# Force cask installs to overwrite apps previously installed outside Homebrew.
# Without this, brew's auto-adopt fails when the existing app's version doesn't
# match the cask (e.g. /Applications/calibre.app 9.5.0 vs cask 9.7.0).
export HOMEBREW_CASK_OPTS="--force"

# Brew 6+ requires explicit trust for third-party taps. Trust the ones our
# Brewfiles depend on; otherwise `brew bundle` errors out with "Refusing to
# load formula ... from untrusted tap".
TRUSTED_TAPS=(
  anomalyco/tap            # hex (and opencode via ~/Brewfile.local)
  homebrew-ffmpeg/ffmpeg   # full ffmpeg with codecs
  amiaopensource/amiaos    # ffmpeg dep (amia)
  lescanauxdiscrets/tap    # ffmpeg dep (zvbi)
  stripe/stripe-cli        # stripe
  superhighfives/tools     # pack
)
for tap in "${TRUSTED_TAPS[@]}"; do
  brew trust "${tap}" 2>/dev/null || true
done

if [[ -f "${DOTFILES_DIR}/Brewfile" ]]; then
  brew_bundle --file="${DOTFILES_DIR}/Brewfile"
  print_success "Homebrew packages installed"
else
  print_error "Brewfile not found at ${DOTFILES_DIR}/Brewfile"
fi

# Install personal apps if Brewfile.personal is present (unless --skip-personal)
if [[ "${SKIP_PERSONAL}" == true ]]; then
  print_info "Skipping personal apps (--skip-personal)"
elif [[ -f "${DOTFILES_DIR}/Brewfile.personal" ]]; then
  print_info "Installing personal apps..."
  brew_bundle --file="${DOTFILES_DIR}/Brewfile.personal"
  print_success "Personal apps installed"

  # Point calibre at the library in iCloud Drive (~/Documents/Library/Books).
  # calibre keeps the path in global.py.json; it fills in every other default itself.
  if [[ "${OS}" == "Darwin" ]]; then
    calibre_prefs="${HOME}/Library/Preferences/calibre/global.py.json"
    mkdir -p "$(dirname "${calibre_prefs}")"
    python3 - "${calibre_prefs}" "${HOME}/Library/Mobile Documents/com~apple~CloudDocs/Documents/Library/Books" <<'PY'
import json, os, sys
path, library = sys.argv[1], sys.argv[2]
prefs = json.load(open(path)) if os.path.exists(path) else {}
prefs["library_path"] = library
json.dump(prefs, open(path, "w"), indent=2, sort_keys=True)
PY
    print_success "calibre library set to ~/Documents/Library/Books"
  fi
fi

# Install local-only apps if ~/Brewfile.local is present
if [[ -f "${HOME}/Brewfile.local" ]]; then
  print_info "Installing local-only apps from ~/Brewfile.local..."
  brew_bundle --file="${HOME}/Brewfile.local"
  print_success "Local-only apps installed"
fi

# --- Mac App Store apps ---
print_step "Installing Mac App Store apps"
if ! command -v mas &>/dev/null; then
  print_info "mas not found — skipping App Store installs"
else
  for entry in "${MAS_APPS[@]}"; do
    app_name="${entry%%|*}"
    app_id="${entry##*|}"

    # Skip if already installed
    if mas list | grep -q "^${app_id} "; then
      print_success "${app_name} already installed"
      continue
    fi

    if [[ "${INTERACTIVE}" == true ]]; then
      printf "  Install %s from the App Store? [y/N] " "${app_name}"
      read -r answer
      if [[ "${answer}" != [yY]* ]]; then
        print_info "Skipped ${app_name}"
        continue
      fi
    fi

    if mas install "${app_id}"; then
      print_success "${app_name} installed"
    else
      print_error "Failed to install ${app_name} — skipping"
    fi
  done
fi

# --- mise (runtime version manager) ---
print_step "Setting up mise"
if ! command -v mise &>/dev/null && [[ ! -x "$HOME/.local/bin/mise" ]]; then
  print_info "Installing mise..."
  curl https://mise.run | sh
  export PATH="$HOME/.local/bin:$PATH"
  print_success "mise installed"
else
  print_success "mise already installed"
fi

if [[ -x "$HOME/.local/bin/mise" ]]; then
  MISE_BIN="$HOME/.local/bin/mise"
else
  MISE_BIN="$(command -v mise)"
fi

if [[ -f "${DOTFILES_DIR}/.tool-versions" ]]; then
  print_info "Installing runtimes from .tool-versions..."
  if "${MISE_BIN}" -C "${DOTFILES_DIR}" install --yes; then
    print_success "Runtimes installed"
  else
    print_error "Failed to install some runtimes — check mise configuration"
  fi
fi

# --- Blood (programming language) ---
# .zshenv puts ~/.blood/bin on PATH. A failure is not fatal: Blood has no
# prebuilt toolchain for some platforms, such as Intel Macs.
print_step "Setting up Blood"
if [[ -x "${HOME}/.blood/bin/blood" ]]; then
  print_success "Blood already installed (update with: blood update)"
elif curl -fsSL https://blood-lang.org/install.sh | sh; then
  print_success "Blood installed"
else
  print_error "Failed to install Blood — skipping"
fi

# --- Default shell ---
# The prompt (starship) and zsh plugins come from the Brewfile.
print_step "Setting zsh as the default shell"
ZSH_BIN="$(command -v zsh)"
if [[ "${SHELL##*/}" != "zsh" ]]; then
  if ! grep -qx "${ZSH_BIN}" /etc/shells; then
    echo "${ZSH_BIN}" | sudo tee -a /etc/shells
  fi
  sudo chsh -s "${ZSH_BIN}" "${USER}"
  print_success "Default shell set to ${ZSH_BIN}"
else
  print_success "zsh is already the default shell"
fi

# --- SSH key ---
print_step "Setting up SSH"
mkdir -p "${HOME}/.ssh"
chmod 700 "${HOME}/.ssh"

# WSL can use 1Password for Windows' SSH agent instead of a local ssh-agent
# (see below). These stay empty/false everywhere else.
USE_1PASSWORD_SSH=false
WIN_SSH_DIR="/mnt/c/Windows/System32/OpenSSH"
OP_SSH_SIGN=""
# Print a Windows environment variable (e.g. LOCALAPPDATA) as a WSL path.
# cmd.exe runs from /mnt/c: from a WSL folder it warns about UNC paths.
win_path() {
  local p
  p="$(cd /mnt/c && cmd.exe /c "echo %$1%" 2>/dev/null | tr -d '\r')" || return 1
  [[ -n "${p}" && "${p}" != "%$1%" ]] || return 1
  wslpath -u "${p}" 2>/dev/null
}

# Later steps clone over SSH non-interactively (e.g. the skills installer),
# and on a fresh machine github.com isn't in known_hosts yet, so ssh fails
# with "Host key verification failed". Pin GitHub's published ed25519 key
# (https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints)
# rather than trusting whatever ssh-keyscan returns.
GITHUB_HOST_KEY="github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl"
if ! ssh-keygen -F github.com -f "${HOME}/.ssh/known_hosts" >/dev/null 2>&1; then
  echo "${GITHUB_HOST_KEY}" >> "${HOME}/.ssh/known_hosts"
  chmod 600 "${HOME}/.ssh/known_hosts"
  print_success "Added github.com to known_hosts"
else
  print_success "github.com already in known_hosts"
fi

if [[ ! -f "${HOME}/.ssh/id_ed25519" ]]; then
  if [[ "${INTERACTIVE}" == true ]]; then
    print_info "Generating SSH key..."
    ssh-keygen -t ed25519 -f "${HOME}/.ssh/id_ed25519" -C "${SSH_EMAIL}"
    if [[ "${IS_MAC}" == true ]]; then
      ssh-add --apple-use-keychain "${HOME}/.ssh/id_ed25519"
      print_success "SSH key generated and added to Keychain"
    else
      print_success "SSH key generated"
    fi
    echo ""
    print_info "Add your public key to GitHub: https://github.com/settings/keys"
    cat "${HOME}/.ssh/id_ed25519.pub"
    echo ""
  else
    print_info "Skipping SSH key generation (non-interactive mode)"
  fi
else
  print_success "SSH key already exists"
  # On a fresh machine the credential Apple's ssh-agent uses to auto-load the
  # key doesn't exist yet, so cache it once here. Silent no-op if it's already
  # stored (as it is once macOS has managed the key), so this is safe to re-run.
  if [[ "${IS_MAC}" == true && "${INTERACTIVE}" == true ]]; then
    print_info "Ensuring SSH passphrase is cached in the Keychain..."
    ssh-add --apple-use-keychain "${HOME}/.ssh/id_ed25519" \
      || print_info "Skipped — add later with: ssh-add --apple-use-keychain ~/.ssh/id_ed25519"
  fi
fi

# Make on-demand Keychain loading explicit so we don't need an ssh-add in shell
# startup. Apple's launchd ssh-agent already re-adds the key on login, but the
# old startup ssh-add ran below p10k's instant-prompt block before the agent was
# ready — losing that race, it prompted for a passphrase, and that console
# prompt broke instant prompt. ~/.ssh/config is machine-local and untracked —
# different laptops have different host/key setups — so we manage just this
# block via a marker instead of shipping a whole config. Host-specific
# IdentityAgent blocks elsewhere in the file still win for their hosts
# (first-match-wins). macOS only: Linux OpenSSH rejects the UseKeychain option.
if [[ "${IS_MAC}" == true && -f "${HOME}/.ssh/id_ed25519" ]]; then
  SSH_CONFIG="${HOME}/.ssh/config"
  # Before .ssh/config became machine-local, stow linked it into the repo.
  # Machines set up back then still carry that symlink, now dangling — every
  # test below reads through it and reports "no config", then the append fails
  # with "No such file or directory". Clear the broken link so we can write a
  # real file. Only symlinks pointing into the repo; never a live config.
  if [[ -L "${SSH_CONFIG}" && ! -e "${SSH_CONFIG}" ]]; then
    target="$(readlink "${SSH_CONFIG}")"
    case "${target}" in
      "${DOTFILES_DIR}"/*|*"/dotfiles/"*)
        print_info "Removing dangling ~/.ssh/config symlink (was stowed from dotfiles)"
        rm "${SSH_CONFIG}"
        ;;
    esac
  fi
  KEYCHAIN_MARKER="# >>> dotfiles: load default identity from Keychain >>>"
  if ! grep -qF "${KEYCHAIN_MARKER}" "${SSH_CONFIG}" 2>/dev/null; then
    print_info "Adding Keychain SSH config block..."
    cat >> "${SSH_CONFIG}" <<EOF

${KEYCHAIN_MARKER}
Host *
    AddKeysToAgent yes
    UseKeychain yes
    IdentityFile ~/.ssh/id_ed25519
# <<< dotfiles: load default identity from Keychain <<<
EOF
    chmod 600 "${SSH_CONFIG}"
    print_success "Keychain SSH config added"
  else
    print_success "Keychain SSH config already present"
  fi
elif [[ "${IS_MAC}" != true && -f "${HOME}/.ssh/id_ed25519" ]]; then
  # Linux has no Keychain-backed agent. .zshrc starts one shared ssh-agent per
  # login; this makes the first ssh use load the key into it, so the
  # passphrase is asked once per session instead of on every signed commit.
  SSH_CONFIG="${HOME}/.ssh/config"
  AGENT_MARKER="# >>> dotfiles: load default identity into ssh-agent >>>"
  if ! grep -qF "${AGENT_MARKER}" "${SSH_CONFIG}" 2>/dev/null; then
    print_info "Adding ssh-agent SSH config block..."
    cat >> "${SSH_CONFIG}" <<EOF

${AGENT_MARKER}
Host *
    AddKeysToAgent yes
    IdentityFile ~/.ssh/id_ed25519
# <<< dotfiles: load default identity into ssh-agent <<<
EOF
    chmod 600 "${SSH_CONFIG}"
    print_success "ssh-agent SSH config added"
  else
    print_success "ssh-agent SSH config already present"
  fi

  key_fp="$(ssh-keygen -lf "${HOME}/.ssh/id_ed25519.pub" 2>/dev/null | awk '{print $2}')" || key_fp=""

  # On WSL, 1Password for Windows can serve the key instead. Its SSH agent
  # unlocks with 1Password (or Windows Hello), so there's no passphrase to
  # type after a restart. WSL reaches it through Windows' own ssh.exe (not Git
  # for Windows' one) and signs commits with 1Password's op-ssh-sign-wsl.exe;
  # the git settings for both are written below. Used only once the key is in
  # 1Password and Settings > Developer > "Use the SSH agent" is on. Until
  # then, the local ssh-agent setup applies.
  if [[ "${IS_WSL}" == true && -n "${key_fp}" && -x "${WIN_SSH_DIR}/ssh-add.exe" ]]; then
    win_appdata="$(win_path LOCALAPPDATA)" || win_appdata=""
    # Store installs put it on the WindowsApps path; the direct installer
    # puts it in the app folder.
    for candidate in "${win_appdata}/Microsoft/WindowsApps/op-ssh-sign-wsl.exe" \
                     "${win_appdata}/1Password/app/8/op-ssh-sign-wsl.exe"; do
      if [[ -n "${win_appdata}" && -e "${candidate}" ]]; then
        OP_SSH_SIGN="${candidate}"
        break
      fi
    done
    if [[ -n "${OP_SSH_SIGN}" ]]; then
      op_keys="$("${WIN_SSH_DIR}/ssh-add.exe" -l 2>/dev/null | tr -d '\r')" || op_keys=""
      if grep -qF "${key_fp}" <<<"${op_keys}"; then
        USE_1PASSWORD_SSH=true
      fi
    fi
  fi

  if [[ "${USE_1PASSWORD_SSH}" == true ]]; then
    print_success "SSH key served by 1Password's SSH agent (no passphrase needed)"
    # Windows' ssh.exe reads the Windows known_hosts, not WSL's, so pin
    # GitHub's key there too, or the skill clones below fail host key checks.
    win_home="$(win_path USERPROFILE)" || win_home=""
    if [[ -n "${win_home}" ]] && ! ssh-keygen -F github.com -f "${win_home}/.ssh/known_hosts" >/dev/null 2>&1; then
      mkdir -p "${win_home}/.ssh"
      echo "${GITHUB_HOST_KEY}" >> "${win_home}/.ssh/known_hosts"
      print_success "Added github.com to the Windows known_hosts"
    fi
  else
    # Load the key into the agent now, while the terminal can still show the
    # passphrase prompt. Later steps clone private repos over SSH behind a
    # spinner (the skills installer), which hides the prompt, so the clone
    # hangs until it times out. Reuses .zshrc's fixed agent socket, so the key
    # stays loaded for every shell until WSL or the machine restarts.
    # ssh-add -l exits 1 for an empty agent and 2 for no agent; `|| rc=$?`
    # keeps set -e from aborting on either.
    rc=0; ssh-add -l >/dev/null 2>&1 || rc=$?
    if [[ ${rc} == 2 ]]; then
      export SSH_AUTH_SOCK="${XDG_RUNTIME_DIR:-${HOME}/.ssh}/ssh-agent.sock"
      rc=0; ssh-add -l >/dev/null 2>&1 || rc=$?
      if [[ ${rc} == 2 ]]; then
        rm -f "${SSH_AUTH_SOCK}"
        eval "$(ssh-agent -a "${SSH_AUTH_SOCK}")" >/dev/null
      fi
    fi
    loaded_keys="$(ssh-add -l 2>/dev/null)" || loaded_keys=""
    if [[ -n "${key_fp}" ]] && grep -qF "${key_fp}" <<<"${loaded_keys}"; then
      print_success "SSH key already loaded in ssh-agent"
    elif [[ "${INTERACTIVE}" == true ]]; then
      print_info "Loading SSH key into ssh-agent (enter its passphrase)..."
      if ssh-add "${HOME}/.ssh/id_ed25519"; then
        print_success "SSH key loaded in ssh-agent"
      else
        print_error "SSH key not loaded - private skill repos may fail to clone. Run ssh-add, then re-run install.sh"
      fi
    else
      print_info "SSH key not in ssh-agent (non-interactive) - private skill repos may fail to clone"
    fi
  fi
fi

# Set up allowed_signers for git commit signing
if [[ -f "${HOME}/.ssh/id_ed25519.pub" ]]; then
  if [[ ! -f "${HOME}/.ssh/allowed_signers" ]] || ! grep -q "${SSH_EMAIL}" "${HOME}/.ssh/allowed_signers" 2>/dev/null; then
    print_info "Configuring SSH commit signing..."
    echo "${SSH_EMAIL} $(cat "${HOME}/.ssh/id_ed25519.pub")" >> "${HOME}/.ssh/allowed_signers"
    print_success "SSH signing configured"
  else
    print_success "SSH signing already configured"
  fi
fi

# --- Linux git credential helper ---
# The tracked .gitconfig uses osxkeychain, which only exists on macOS. On Linux,
# ~/.gitconfig.linux.local (included last) clears it and uses gh instead.
# Regenerated on every run; put personal overrides in ~/.gitconfig.local.
if [[ "${IS_MAC}" != true ]]; then
  print_step "Configuring git credential helper"
  GIT_LINUX_CONFIG="${HOME}/.gitconfig.linux.local"
  # gh is installed by the Brewfile and authenticated below; it serves as the
  # credential helper for GitHub over HTTPS. Written here rather than via
  # `gh auth setup-git`, which would edit the stowed (tracked) ~/.gitconfig.
  cat > "${GIT_LINUX_CONFIG}" <<'EOF'
# Generated by dotfiles install.sh (Linux) — edits are overwritten.
[credential]
	helper =
[credential "https://github.com"]
	helper =
	helper = !gh auth git-credential
[credential "https://gist.github.com"]
	helper =
	helper = !gh auth git-credential
EOF
  if [[ "${USE_1PASSWORD_SSH}" == true ]]; then
    cat >> "${GIT_LINUX_CONFIG}" <<EOF
# WSL: git over SSH and commit signing use 1Password for Windows' SSH agent.
[core]
	sshCommand = ${WIN_SSH_DIR}/ssh.exe
[gpg "ssh"]
	program = ${OP_SSH_SIGN}
EOF
  fi
  rm -f "${HOME}/.gitconfig.platform.local"  # replaced by .gitconfig.linux.local
  print_success "Wrote ${GIT_LINUX_CONFIG}"
fi

# --- Link dotfiles with stow ---
print_step "Linking dotfiles"
if ! command -v stow &>/dev/null; then
  brew install stow
fi

# Stow refuses to overwrite symlinks that aren't already relative-style stow
# links. Earlier installs (or manual fixes) may have left absolute-path
# symlinks pointing at files in the dotfiles repo, or at ~/.npmrc.local
# (set up by this script's overlay block). Clear those so stow can reclaim
# them. Only delete symlinks; never touch real files.
for f in .npmrc; do
  link="${HOME}/${f}"
  if [[ -L "${link}" ]]; then
    target="$(readlink "${link}")"
    case "${target}" in
      "${DOTFILES_DIR}"/*|*"/dotfiles/"*|"${HOME}/.npmrc.local"|".npmrc.local")
        rm "${link}"
        ;;
    esac
  fi
done

# Zed and atuin auto-create their config files on first launch. If those
# exist as real files, stow's --adopt would pull their defaults into the
# repo. Remove them so stow can create clean symlinks to our versions.
# For Zed, ensure ~/.config/zed exists as a real directory so stow unfolds
# into per-file symlinks. Otherwise stow links the whole dir and Zed's
# local data (prompts/, themes/) ends up written into this repo.
ZED_DIR="${HOME}/.config/zed"
if [[ -L "${ZED_DIR}" ]]; then
  rm "${ZED_DIR}"
fi
mkdir -p "${ZED_DIR}"
# Drop any pre-existing settings.json/keymap.json — whether real files (which
# would trigger --adopt and overwrite the repo with Zed's defaults) or stray
# symlinks (e.g. absolute-path links stow won't recognise as its own and would
# refuse with a "not owned by stow" conflict).
for f in settings.json keymap.json; do
  path="${ZED_DIR}/${f}"
  if [[ -e "${path}" || -L "${path}" ]]; then
    rm "${path}"
  fi
done

# Same for Hex: make its folder real so stow links only settings.json, not
# the whole folder (which would put its models and history in this repo).
if [[ "$(uname)" == "Darwin" ]]; then
  HEX_DIR="${HOME}/Library/Application Support/hex"
  if [[ -L "${HEX_DIR}" ]]; then
    rm "${HEX_DIR}"
  fi
  mkdir -p "${HEX_DIR}"
fi

ATUIN_DIR="${HOME}/.config/atuin"
if [[ -d "${ATUIN_DIR}" && ! -L "${ATUIN_DIR}" ]]; then
  if [[ -f "${ATUIN_DIR}/config.toml" && ! -L "${ATUIN_DIR}/config.toml" ]]; then
    rm "${ATUIN_DIR}/config.toml"
  fi
  rmdir "${ATUIN_DIR}" 2>/dev/null || true
fi

# Older versions of `operator install` replaced stow's relative links with
# absolute ones, which stow then refuses as "not owned by stow". Drop links
# that already point at the repo copy so stow can recreate them.
for f in operator pastor; do
  path="${HOME}/.local/bin/${f}"
  if [[ -L "${path}" && "${path}" -ef "${DOTFILES_DIR}/.local/bin/${f}" ]]; then
    rm "${path}"
  fi
done

print_info "Linking dotfiles with stow..."
# --adopt moves existing files into the repo and replaces them with symlinks.
# We then restore the repo versions with git checkout, so the symlinked files
# end up with the content we actually want. This avoids needing to manually
# back up existing dotfiles before running the script.
# ~/Library is macOS-only; don't create it on Linux.
STOW_EXTRA=()
if [[ "${IS_MAC}" == false ]]; then
  STOW_EXTRA+=(--ignore='^Library$')
fi
# (The ${arr[@]+...} form keeps macOS's bash 3.2 happy with an empty array under set -u.)
stow --adopt ${STOW_EXTRA[@]+"${STOW_EXTRA[@]}"} --dir="${DOTFILES_DIR}" --target="${HOME}" .
print_info "Restoring repo versions..."
git -C "${DOTFILES_DIR}" checkout .
print_success "Dotfiles linked"

# OpenCode and Claude Code load this after the tracked global instructions.
# Keep it as a real, machine-local file so work-specific rules never enter the
# public repository.
touch "${HOME}/INSTRUCTIONS.local.md"
print_success "Local agent instructions ready"

# OpenCode reads both instruction files through `instructions` in
# opencode.jsonc. Claude Code reads only ~/.claude/CLAUDE.md, which stow
# ignores, so write a stub that imports both files. Do not overwrite a file
# that already exists; warn when it does not import the shared rules.
claude_md="${HOME}/.claude/CLAUDE.md"
mkdir -p "${HOME}/.claude"
if [[ ! -e "${claude_md}" ]]; then
  printf '@~/INSTRUCTIONS.md\n@~/INSTRUCTIONS.local.md\n' > "${claude_md}"
  print_success "Created ~/.claude/CLAUDE.md importing ~/INSTRUCTIONS.md"
elif ! grep -qF '@~/INSTRUCTIONS.md' "${claude_md}"; then
  print_info "~/.claude/CLAUDE.md exists but does not import ~/INSTRUCTIONS.md - add '@~/INSTRUCTIONS.md' to it"
fi

# Stow ignores .claude, so link Claude Code's user settings to the tracked
# file directly. Claude Code then writes setting changes into the repo, where
# they show up in `git diff`. Back up a real file before replacing it, so no
# local settings are lost; merge anything useful from the backup by hand.
claude_settings="${HOME}/.claude/settings.json"
claude_settings_target="${DOTFILES_DIR}/.claude/settings.json"
if [[ ! -L "${claude_settings}" || "$(readlink "${claude_settings}")" != "${claude_settings_target}" ]]; then
  if [[ -e "${claude_settings}" && ! -L "${claude_settings}" ]]; then
    backup="${claude_settings}.backup.$(date +%Y%m%d%H%M%S)"
    mv "${claude_settings}" "${backup}"
    print_info "Moved existing ~/.claude/settings.json to ${backup}"
  fi
  ln -sfn "${claude_settings_target}" "${claude_settings}"
  print_success "Linked ~/.claude/settings.json -> ${claude_settings_target}"
fi

claude_agents="${HOME}/.claude/agents"
claude_agents_target="${DOTFILES_DIR}/.claude/agents"
if [[ ! -L "${claude_agents}" || "$(readlink "${claude_agents}")" != "${claude_agents_target}" ]]; then
  if [[ -e "${claude_agents}" && ! -L "${claude_agents}" ]]; then
    backup="${claude_agents}.backup.$(date +%Y%m%d%H%M%S)"
    mv "${claude_agents}" "${backup}"
    print_info "Moved existing ~/.claude/agents to ${backup}"
  fi
  ln -sfn "${claude_agents_target}" "${claude_agents}"
  print_success "Linked ~/.claude/agents -> ${claude_agents_target}"
fi

# If ~/.npmrc.local exists, point ~/.npmrc at it. npm/pnpm/bun read ~/.npmrc
# directly with no include mechanism, so we override the stow-managed symlink.
# All other .local overlays (.zshrc.local, .gitconfig.local, opencode.local.jsonc)
# live directly at their expected paths under ~/ - no machinery needed.
if [[ -f "${HOME}/.npmrc.local" ]]; then
  print_info "Linking ~/.npmrc -> ~/.npmrc.local"
  ln -sfn "${HOME}/.npmrc.local" "${HOME}/.npmrc"
  print_success "Local .npmrc linked"
fi

# uv and uvx are commonly invoked outside a project directory. Give their mise
# shims an explicit global default rather than relying only on ~/.tool-versions.
while read -r tool version _; do
  if [[ "${tool}" == "uv" ]]; then
    print_info "Setting global uv version to ${version}..."
    "${MISE_BIN}" use --global --yes "uv@${version}"
    print_success "Global uv version configured"
    break
  fi
done < "${DOTFILES_DIR}/.tool-versions"

# The skills CLI resolves GitHub-hosted sources through authenticated APIs.
# Authenticate after gh and SSH are configured, but before installing skills.
print_step "Authenticating GitHub CLI"
if gh auth status --hostname github.com &>/dev/null; then
  print_success "GitHub CLI already authenticated"
elif [[ -t 0 ]]; then
  gh auth login --hostname github.com
  print_success "GitHub CLI authenticated"
else
  print_error "GitHub authentication is required before installing agent skills. Run: gh auth login"
  exit 1
fi

# Skill sources clone over SSH, and commits are SSH-signed, so the local key
# must be registered on GitHub as both an authentication and a signing key.
# A fresh machine's key isn't, and the default gh token can't upload keys, so
# check the public key lists first and only widen the token's scopes when
# something actually needs adding.
pubkey="${HOME}/.ssh/id_ed25519.pub"
if [[ -f "${pubkey}" ]]; then
  print_step "Registering SSH key with GitHub"
  key_body="$(awk '{print $2}' "${pubkey}")"
  gh_login="$(gh api user --jq .login)"
  # `hostname` can return a Tailscale FQDN (e.g. air.tail1234.ts.net), so
  # prefer the macOS LocalHostName and fall back to the short hostname.
  if [[ "${IS_MAC}" == true ]]; then
    key_title="$(scutil --get LocalHostName)"
  else
    key_title="$(hostname -s)"
  fi
  missing_types=()
  gh api "users/${gh_login}/keys" --jq '.[].key' | grep -qF "${key_body}" \
    || missing_types+=(authentication)
  gh api "users/${gh_login}/ssh_signing_keys" --jq '.[].key' | grep -qF "${key_body}" \
    || missing_types+=(signing)
  if [[ ${#missing_types[@]} -eq 0 ]]; then
    print_success "SSH key already registered with GitHub"
  elif [[ -t 0 ]]; then
    # write:* is enough to add keys; admin:* would also let the stored token
    # delete any key on the account.
    gh auth refresh --hostname github.com --scopes write:public_key,write:ssh_signing_key
    for key_type in "${missing_types[@]}"; do
      gh ssh-key add "${pubkey}" --title "${key_title}" --type "${key_type}"
      print_success "SSH key added to GitHub as ${key_type} key"
    done
  else
    print_error "SSH key isn't registered with GitHub (${missing_types[*]}). Add it at https://github.com/settings/keys"
    exit 1
  fi
fi

# --- Agent skills ---
# Install skills from GitHub via the `skills` CLI, then symlink them into
# each agent's global skills dir. The install-skills.sh script handles
# fetching from remote sources; the block below wires up local symlinks.
print_step "Installing agent skills"
skills_script="${DOTFILES_DIR}/scripts/install-skills.sh"
if [[ -x "${skills_script}" ]]; then
  if [[ "${SKIP_PERSONAL}" == true ]]; then
    "${skills_script}" --skip-personal
  else
    "${skills_script}"
  fi
  print_success "Agent skills installed"
else
  print_info "install-skills.sh not found or not executable — skipping"
fi

# Skills are installed (not committed) into ~/.agents/skills by the script
# above; the .agents dir itself is stowed from this repo (the portable
# agent-skills convention, shared across tools). Claude Code looks for personal
# skills in ~/.claude/skills, which stow ignores, so just point that at the
# shared dir. One symlink - no extra CLI, node or network - and any `skills`
# CLI updates landing in ~/.agents flow through automatically.
if [[ -d "${HOME}/.agents/skills" ]]; then
  print_step "Linking agent skills into Claude Code"
  mkdir -p "${HOME}/.claude"
  # Migrate an existing real directory (e.g. one the skills CLI created) to a
  # link; leave a correct symlink alone. ln -sfn then makes it authoritative.
  [[ -L "${HOME}/.claude/skills" ]] || rm -rf "${HOME}/.claude/skills"
  ln -sfn "../.agents/skills" "${HOME}/.claude/skills"
  print_success "Linked ~/.claude/skills -> ~/.agents/skills"

  # OpenCode reads commands from ~/.config/opencode/commands/<name>.md. For
  # every skill at ~/.agents/skills/<name>/SKILL.md, ensure a matching symlink
  # exists. These symlinks are gitignored - install.sh is the source of truth,
  # so re-run it after adding a skill (the loop is idempotent).
  # Use an absolute target: ~/.config/opencode is stowed (a symlink into this
  # repo), so a relative target resolves from the repo, not from $HOME.
  print_step "Linking agent skills into OpenCode"
  mkdir -p "${HOME}/.config/opencode/commands"
  for skill in "${HOME}"/.agents/skills/*/SKILL.md; do
    [[ -f "${skill}" ]] || continue
    name="$(basename "$(dirname "${skill}")")"
    link="${HOME}/.config/opencode/commands/${name}.md"
    target="${HOME}/.agents/skills/${name}/SKILL.md"
    if [[ -L "${link}" && "$(readlink "${link}")" == "${target}" ]]; then
      continue
    fi
    ln -sfn "${target}" "${link}"
    print_success "Linked /${name} -> SKILL.md"
  done
fi

# --- Claude Code MCP servers ---
print_step "Setting up Claude Code MCP servers"
if ! command -v claude &>/dev/null; then
  print_info "claude CLI not found — skipping MCP server setup"
else
  for entry in "${MCP_SERVERS[@]}"; do
    mcp_name="${entry%%|*}"
    rest="${entry#*|}"
    mcp_transport="${rest%%|*}"
    mcp_url="${rest##*|}"

    # Skip if already registered (mcp get exits non-zero when absent).
    if claude mcp get "${mcp_name}" &>/dev/null; then
      print_success "MCP '${mcp_name}' already registered"
      continue
    fi

    if claude mcp add --scope user --transport "${mcp_transport}" "${mcp_name}" "${mcp_url}"; then
      print_success "MCP '${mcp_name}' registered"
    else
      print_error "Failed to register MCP '${mcp_name}' — skipping"
    fi
  done
fi

# --- Secrets ---
print_step "Setting up secrets"
if [[ ! -f "${HOME}/.secrets" ]]; then
  cp "${DOTFILES_DIR}/.secrets.example" "${HOME}/.secrets"
  print_success "Created ~/.secrets from template"

  if [[ "${INTERACTIVE}" == true ]]; then
    echo ""
    print_info "npm uses an auth token for publishing packages."
    print_info "You can generate one at: https://www.npmjs.com/settings/tokens"
    echo ""
    printf "  Enter your NPM_TOKEN (or press Enter to skip): "
    read -r npm_token
    if [[ -n "${npm_token}" ]]; then
      # -i.bak works with both BSD (macOS) and GNU sed; plain -i '' is BSD-only.
      sed -i.bak 's|# export NPM_TOKEN=""|export NPM_TOKEN="'"${npm_token}"'"|' "${HOME}/.secrets"
      rm -f "${HOME}/.secrets.bak"
      print_success "NPM_TOKEN saved to ~/.secrets"
    else
      print_info "Skipped — you can add it later in ~/.secrets"
    fi
  else
    print_info "Non-interactive mode — edit ~/.secrets manually to add tokens"
  fi
else
  print_success "~/.secrets already exists"
fi

# --- Editor extensions ---
# Zed reads .config/zed/settings.json and auto-installs the extensions listed
# under `auto_install_extensions` on first launch - no install step needed.
print_step "Editor extensions"
if [[ "${IS_WSL}" == true ]]; then
  print_info "Zed runs on the Windows side — windows/install.ps1 installs it and copies its settings"
elif [[ "${IS_MAC}" == false ]]; then
  print_info "Skipping Zed check on Linux"
elif [[ -d "/Applications/Zed.app" ]]; then
  print_success "Zed will auto-install extensions on first launch"
else
  print_info "Zed is not installed yet - run \`brew bundle\` first"
fi

# --- Raycast settings ---
if [[ "${IS_MAC}" == true ]]; then
  print_step "Setting up Raycast"
  RAYCAST_CONFIG="${DOTFILES_DIR}/Raycast.rayconfig"
  if [[ -f "${RAYCAST_CONFIG}" ]]; then
    print_info "Importing Raycast settings..."
    open "${RAYCAST_CONFIG}"
    print_success "Raycast settings import triggered"
  else
    print_info "No Raycast.rayconfig found — export your settings via Raycast > Settings > Advanced > Export"
  fi
fi

# --- Config drift check ---
# .config tracking uses an allowlist model, so a newly installed tool can drop
# config that git silently ignores. Surface any such drift (non-fatal) — the
# `|| print_info` guard keeps set -e from aborting the install on exit 1. See
# scripts/config-drift.sh and the "Config tracking" section of the README.
drift_script="${DOTFILES_DIR}/scripts/config-drift.sh"
if [[ -x "${drift_script}" ]]; then
  print_step "Checking .config drift"
  "${drift_script}" || print_info "Review the drift above, then update .gitignore (see 'Config tracking' in README)"
fi

# --- Done ---
cat <<EOF

${green}✔ All done!${reset}

${yellow}Manual steps remaining:${reset}

  1. ${blue}rclone (optional):${reset}
     # Restore ~/.config/rclone/rclone.conf from 1Password
     # Or run: rclone config

  2. ${blue}control-room (optional):${reset}
     # Restore ~/.config/control-room/app-private-key.pem from 1Password
     # See ~/.config/control-room/README.md

  3. ${blue}Restart your terminal${reset} to apply all changes.

EOF

if [[ "${IS_WSL}" == true ]]; then
  cat <<EOF
${yellow}WSL:${reset} for the native Windows apps (1Password, Zed, browsers, …) and their
settings, run this in a new terminal (it starts PowerShell on the Windows side):

  winsetup

EOF
fi
