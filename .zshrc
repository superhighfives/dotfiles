# --- tmux in Zed, Ghostty and Terminal ---
# Terminals in these apps (and Zed's Terminal Threads) open inside tmux, so
# shells and running programs survive an app restart. Each one takes a detached
# session for its project if one exists (where you left off), otherwise a new one.
# Rex is left out: it is a multiplexer itself (TERM_PROGRAM=rex).
# Runs only for local, interactive shells on a TTY. `zsh -c` shells (Zed's
# environment load, agent tool calls), SSH logins (Ghostty forwards
# TERM_PROGRAM) and shells already in tmux are skipped.
# Set NO_TMUX=1 to skip it for one terminal.
if [[ $TERM_PROGRAM == (zed|ghostty|Apple_Terminal) && -z $TMUX && -z $NO_TMUX ]] \
    && [[ -z $SSH_CONNECTION && -z $ZSH_EXECUTION_STRING ]] \
    && [[ -o interactive && -t 0 && -t 1 ]] && (( $+commands[tmux] )); then
  () {
    local root=${$(git rev-parse --show-toplevel 2>/dev/null):-$PWD}
    local base=${${root:t}//[.:]/_} name line attached claimed sname spath fd n=1
    local lock=${TMPDIR:-/tmp}/zsh-tmux-pick.lock
    # Zed starts the Terminal Thread and the terminal panel at the same time.
    # Without a lock, both shells see the same free session and attach to it.
    # The lock makes the pick atomic, and @claimed hides a picked session from
    # other shells for a few seconds, until its client attaches.
    zmodload zsh/system zsh/datetime
    : >> $lock && zsystem flock -t 5 -f fd $lock || return
    # Match on the session's start directory, not its name: git worktrees of
    # one repo share a basename, so names alone pick another worktree's session.
    for line in ${(f)"$(tmux list-sessions -F "#{session_attached}"$'\t'"#{?@claimed,#{@claimed},0}"$'\t'"#{session_name}"$'\t'"#{session_path}" 2>/dev/null)"}; do
      IFS=$'\t' read -r attached claimed sname spath <<< $line
      [[ $attached == 0 ]] && (( EPOCHSECONDS - claimed > 5 )) && [[ $spath == ($root|$root/*) ]] \
        && { name=$sname; break }
    done
    if [[ -z $name ]]; then
      name=$base
      while tmux has-session -t "=$name" 2>/dev/null; do name=$base-$(( ++n )); done
      tmux new-session -d -s "$name" -c "$PWD" || { zsystem flock -u $fd; return 1 }
    fi
    tmux set-option -t "=$name:" @claimed $EPOCHSECONDS
    zsystem flock -u $fd
    tmux attach-session -t "=$name"
  } && exit
  # If tmux fails to start, fall through to a normal shell.
fi

# --- Homebrew ---
# brew shellenv also adds Homebrew's site-functions to fpath, so it must run
# before compinit below.
if [[ -x "/opt/homebrew/bin/brew" ]]; then
  eval "$(/opt/homebrew/bin/brew shellenv)"
elif [[ -x "/usr/local/bin/brew" ]]; then
  eval "$(/usr/local/bin/brew shellenv)"
elif [[ -x "/home/linuxbrew/.linuxbrew/bin/brew" ]]; then
  eval "$(/home/linuxbrew/.linuxbrew/bin/brew shellenv)"
fi

# --- Shell options ---
# The parts of oh-my-zsh's lib/ that we used. Atuin owns history search, but
# zsh still writes $HISTFILE, which atuin can import from.
HISTFILE=~/.zsh_history
HISTSIZE=50000
SAVEHIST=10000
setopt extended_history hist_expire_dups_first hist_ignore_dups hist_ignore_space hist_verify share_history
setopt auto_cd auto_pushd pushd_ignore_dups pushd_minus
setopt interactive_comments

# --- Completion ---
autoload -Uz compinit && compinit
zstyle ':completion:*' menu select
# Case-insensitive, then partial-word and substring matches.
zstyle ':completion:*' matcher-list 'm:{a-zA-Z}={A-Za-z}' 'r:|[._-]=* r:|=*' 'l:|=* r:|=*'
zstyle ':completion:*' list-colors ''
zstyle ':completion:*' use-cache on
zstyle ':completion:*' cache-path "${XDG_CACHE_HOME:-$HOME/.cache}/zsh/compcache"
command -v uv &>/dev/null && eval "$(uv generate-shell-completion zsh)"

# --- Key bindings ---
# Emacs mode. Atuin binds ctrl+r and the up arrow later on.
bindkey -e
bindkey '^[[H' beginning-of-line     # Home
bindkey '^[[F' end-of-line           # End
bindkey '^[[3~' delete-char          # Delete
bindkey '^[[1;5C' forward-word       # ctrl+right
bindkey '^[[1;5D' backward-word      # ctrl+left
bindkey '^[[Z' reverse-menu-complete # shift+tab
autoload -Uz edit-command-line && zle -N edit-command-line
bindkey '^X^E' edit-command-line     # open the command in $EDITOR

# --- Editor ---
code() {
  if command -v zed &>/dev/null; then
    zed "$@"
  else
    nano "$@"
  fi
}

if [[ -n $SSH_CONNECTION ]]; then
  export EDITOR='nano'
elif command -v zed &>/dev/null; then
  export EDITOR='zed --wait'
else
  export EDITOR='nano'
fi

# --- SSH ---
# No ssh-add here. Apple's launchd ssh-agent already re-adds the key on login
# from the Keychain, and ~/.ssh/config (AddKeysToAgent + UseKeychain) covers
# on-demand loading. A startup ssh-add just races that agent: run early enough
# it blocks every new shell on a passphrase prompt.
#
# Linux/WSL has no launchd agent, so start one shared agent per login on a
# fixed socket (every shell reuses it). Still no ssh-add: ~/.ssh/config's
# AddKeysToAgent loads the key on first use, set up by install.sh.
# An inherited agent that answers (e.g. forwarded with ssh -A) is kept;
# ssh-add -l exits 2 only when it can't reach an agent at all.
if [[ "$OSTYPE" == linux* ]]; then
  ssh-add -l &>/dev/null
  if [[ $? == 2 ]]; then
    export SSH_AUTH_SOCK="${XDG_RUNTIME_DIR:-$HOME/.ssh}/ssh-agent.sock"
    ssh-add -l &>/dev/null
    if [[ $? == 2 ]]; then
      rm -f "$SSH_AUTH_SOCK"
      eval "$(ssh-agent -a "$SSH_AUTH_SOCK")" >/dev/null
    fi
  fi
fi

# WSL with 1Password: install.sh points git at Windows' ssh.exe, which talks
# to 1Password's SSH agent. Use it for plain ssh too, so nothing asks for the
# key's passphrase. (Not scp: Windows' scp.exe can't read WSL paths.)
if [[ "$OSTYPE" == linux* ]] && grep -qs "OpenSSH/ssh.exe" ~/.gitconfig.linux.local; then
  alias ssh="/mnt/c/Windows/System32/OpenSSH/ssh.exe"
  alias ssh-add="/mnt/c/Windows/System32/OpenSSH/ssh-add.exe"
fi

# --- Aliases ---
command -v bat &>/dev/null && alias cat='bat'
command -v prettyping &>/dev/null && alias ping='prettyping --nolegend'
command -v htop &>/dev/null && alias top='sudo htop'

command -v eza &>/dev/null && alias ls='eza --icons --group-directories-first'
command -v eza &>/dev/null && alias ll='eza -l --header --icons --git'
command -v eza &>/dev/null && alias la='eza -la --icons'
command -v eza &>/dev/null && alias lt='eza --tree --level=2'

command -v rg &>/dev/null && alias grep='rg'

# The oh-my-zsh git plugin aliases still in use.
alias gco='git checkout'
alias gst='git status'
alias gpr='git pull --rebase'
alias gp='git push'

# Man pages in color. MANROFFOPT stops groff from writing raw escape codes.
if command -v bat &>/dev/null; then
  export MANPAGER="sh -c 'col -bx | bat -l man -p'"
  export MANROFFOPT='-c'
fi

# --- fzf (fuzzy finder) ---
export FZF_DEFAULT_COMMAND='fd --type f --hidden --follow --exclude .git'
export FZF_DEFAULT_OPTS='--height 40% --reverse --border --preview "bat --style=numbers --color=always --line-range :500 {} 2>/dev/null || ls -la {}" --bind="ctrl-o:execute(code {})+abort"'
export FZF_CTRL_T_COMMAND="$FZF_DEFAULT_COMMAND"
export FZF_ALT_C_COMMAND='fd --type d --hidden --follow --exclude .git'
export FZF_ALT_C_OPTS='--preview "ls -la {}"'
source <(fzf --zsh 2>/dev/null) || { [[ -f ~/.fzf.zsh ]] && source ~/.fzf.zsh; }
alias pv="fzf --preview 'bat --color always {}'"
# macOS Option+C types "ç"; elsewhere Alt+C already triggers fzf-cd-widget.
[[ "$OSTYPE" == darwin* ]] && bindkey "ç" fzf-cd-widget

_fzf_comprun() {
  local command=$1
  shift
  case "$command" in
    cd) fzf "$@" --preview 'tree -C {} | head -200' ;;
    *)  fzf "$@" ;;
  esac
}

# --- atuin (shell history) ---
# Must come after fzf so atuin owns ctrl+r. Config lives in ~/.config/atuin/config.toml.
if command -v atuin &>/dev/null; then
  eval "$(atuin init zsh)"
fi

# --- zoxide (smart cd) ---
if command -v zoxide &>/dev/null; then
  eval "$(zoxide init zsh)"
fi

# --- mise (runtime version manager) ---
if [[ -x "$HOME/.local/bin/mise" ]]; then
  eval "$("$HOME/.local/bin/mise" activate zsh)"
elif command -v mise &>/dev/null; then
  eval "$(mise activate zsh)"
fi

# --- ripgrep ---
export RIPGREP_CONFIG_PATH="$HOME/.ripgreprc"

# --- uv (supply chain defense: 1-day minimum release age) ---
# BSD date (macOS) uses -v-1d; GNU date (Linux) uses -d '1 day ago'.
if [[ "$OSTYPE" == darwin* ]]; then
  export UV_EXCLUDE_NEWER="$(date -u -v-1d '+%Y-%m-%dT%H:%M:%SZ')"
else
  export UV_EXCLUDE_NEWER="$(date -u -d '1 day ago' '+%Y-%m-%dT%H:%M:%SZ')"
fi

# --- PATH ---
export PATH="$HOME/bin:$HOME/.local/bin:/usr/local/bin:$PATH"

# LM Studio (conditional)
[[ -d "$HOME/.lmstudio/bin" ]] && export PATH="$PATH:$HOME/.lmstudio/bin"

# gs - fuzzy-switch git branches, sorted by most recent commit, with a log preview vs the default branch
func gs() {
  local base
  base=$(git symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's|^origin/||')
  base=${base:-main}
  git switch $(git for-each-ref --sort=-committerdate --format='%(refname:short)' 'refs/heads/**' | fzf --preview="git log $base..{}")
}

# killport - kill whatever process is listening on the given TCP port(s) (--force sends SIGKILL)
#   killport 3000         killport 3000 --force         killport 3000..3003
func killport() {
  local spec="" sig="TERM"
  for arg in "$@"; do
    case "$arg" in
      --force|-9) sig="KILL" ;;
      *) spec="$arg" ;;
    esac
  done
  if [[ -z "$spec" ]]; then
    echo "usage: killport <port|start..end> [--force]" >&2
    return 1
  fi

  local -a ports
  if [[ "$spec" == *..* ]]; then
    ports=({${spec%%..*}..${spec##*..}})
  else
    ports=("$spec")
  fi

  local port pids hit=0
  for port in "${ports[@]}"; do
    pids=$(lsof -ti "tcp:$port")
    [[ -z "$pids" ]] && continue
    echo "$pids" | xargs kill "-$sig" && hit=1
  done
  if (( ! hit )); then
    echo "killport: nothing listening on $spec" >&2
    return 1
  fi
}

# --- rclone backup mounts (conditional, see .local/bin/backup) ---
if command -v rclone &>/dev/null; then
  alias mount-brightly='backup mount brightly'
  alias mount-general='backup mount general'
  alias mount-titan='backup mount titan'
fi

# opencode local overlay (auto-loads if present)
[[ -f ~/.config/opencode/opencode.local.jsonc ]] && \
  export OPENCODE_CONFIG="$HOME/.config/opencode/opencode.local.jsonc"

# Local overlay (untracked, machine-specific)
[[ -f ~/.zshrc.local ]] && source ~/.zshrc.local

# bun completions
[ -s "$HOME/.bun/_bun" ] && source "$HOME/.bun/_bun"

# --- Prompt and plugins ---
# Config lives in ~/.config/starship.toml.
command -v starship &>/dev/null && eval "$(starship init zsh)"

if [[ -n $HOMEBREW_PREFIX ]]; then
  [[ -f $HOMEBREW_PREFIX/share/zsh-autosuggestions/zsh-autosuggestions.zsh ]] \
    && source $HOMEBREW_PREFIX/share/zsh-autosuggestions/zsh-autosuggestions.zsh
  # zsh-syntax-highlighting must load last: it wraps every widget defined
  # before it (fzf, atuin, zoxide), and misses any defined after.
  [[ -f $HOMEBREW_PREFIX/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh ]] \
    && source $HOMEBREW_PREFIX/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh
fi
