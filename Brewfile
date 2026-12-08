# Taps
tap "amiaopensource/amiaos"          # provides amia for ffmpeg
tap "anomalyco/tap"                  # provides hex
tap "homebrew-ffmpeg/ffmpeg"         # provides ffmpeg tap
tap "lescanauxdiscrets/tap"          # provides zvbi for ffmpeg
tap "stripe/stripe-cli"              # provides stripe
tap "superhighfives/tools"           # provides pack

# --- Core CLI Tools ---
brew "atuin"                         # shell history with sqlite backend (replaces ctrl+r)
brew "bat"                           # cat replacement with syntax highlighting
brew "git-filter-repo"               # rewrite git history (filter-branch alternative)
brew "delta"                         # git diff viewer with syntax highlighting
brew "eza"                            # ls replacement with icons and git support
brew "fd"                            # find replacement, fast and user-friendly
brew "fzf"                           # fuzzy finder for files, history, etc.
brew "gh"                            # GitHub CLI
brew "git"                           # version control
brew "git-lfs"                       # large file storage (filter config lives in .gitconfig)
brew "htop"                          # interactive process viewer
brew "neovim"                        # hyperextensible vim-based text editor
brew "prettyping"                    # prettier ping output
brew "rclone"                        # cloud storage sync
brew "ripgrep"                       # grep replacement, very fast
brew "starship"                      # shell prompt (config in .config/starship.toml)
brew "stow"                          # symlinks dotfiles into ~
brew "tmux"                          # terminal multiplexer
brew "yazi"                          # terminal file manager (used by `backup browse`)
brew "ffmpeg"                        # video thumbnails in yazi
brew "imagemagick"                   # PSD, HEIC, and font previews in yazi
brew "poppler"                       # PDF previews in yazi (pdftoppm)
brew "sevenzip"                      # archive previews in yazi (7zz)
brew "zoxide"                        # smart cd replacement (z/zi)
brew "zsh-autosuggestions"           # suggests commands from history as you type
brew "zsh-syntax-highlighting"       # colors commands as you type

# --- Development ---
brew "biome"                         # JavaScript/TypeScript formatter and linter
brew "cloudflared"                   # Cloudflare Tunnel daemon
brew "flyctl"                        # fly.io CLI for deploying apps
brew "actionlint"                    # GitHub Actions workflow linter
brew "jq"                            # JSON processor
brew "openssl@3"                     # TLS/SSL toolkit
brew "shellcheck"                    # shell script linter
brew "stripe/stripe-cli/stripe" if OS.mac?   # Stripe CLI (formula is macOS-only)
brew "superhighfives/tools/pack"     # pack CLI

# --- Media ---
brew "homebrew-ffmpeg/ffmpeg/ffmpeg" # full ffmpeg (tap version, skip chromaprint to avoid circular dep)
brew "tesseract"                     # OCR engine
brew "whisper.cpp"                   # speech-to-text

# --- Other Tools ---
brew "unar"                          # universal archive extractor (rar, 7z, zip, etc.)

# Everything below is macOS-only: casks, the App Store CLI, and Swift tooling.
# On Windows, the native app equivalents are installed by windows/install.ps1.
if OS.mac?
  brew "mas"                           # Mac App Store CLI
  brew "mint"                          # Swift package manager
  brew "python@3.13"                    # Python for gcloud-cli (CLOUDSDK_PYTHON in .zshenv)
  brew "swiftlint"                     # Swift linter
  brew "xcodegen"                      # generate Xcode projects from YAML

  # --- Casks (macOS Applications) ---
  cask "1password"                     # password manager
  cask "caffeine"                      # prevent mac from sleeping
  cask "discord"                       # chat and communities
  cask "figma"                         # design tool
  cask "gcloud-cli"                    # Google Cloud SDK CLI
  cask "ghostty"                       # terminal emulator
  cask "google-chrome"                 # web browser
  cask "anomalyco/tap/hex"              # local voice dictation
  cask "keycastr"                      # keystroke visualizer
  cask "meetingbar"                    # show upcoming meetings in the menu bar
  cask "obsidian"                      # markdown knowledge base
  cask "openlogi"                      # local-first alternative to Logitech Options+
  cask "raycast"                       # launcher and productivity
  cask "zed"                           # fast editor with native AI agent panel
  cask "pika"                          # the little color picker I made

  # --- Fonts ---
  cask "font-geist-mono"               # buffer font used in Zed
end
