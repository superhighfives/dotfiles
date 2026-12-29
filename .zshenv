# ~/.zshenv — sourced by EVERY zsh invocation (interactive, non-interactive,
# scripts, and processes that inherit this shell's env). Keep this minimal:
# only the PATH/env that *all* contexts need. Interactive niceties (prompt,
# plugins, completions, `mise activate` hook) stay in .zshrc.
#
# This is what makes node/npx/mise resolve in non-interactive contexts — the
# Claude Code Bash tool, scripts, and (when the editor is launched from a
# terminal) MCP servers — without those contexts having to source .zshrc.

# Homebrew (so brew-installed tools are on PATH everywhere).
if [[ -x /opt/homebrew/bin/brew ]]; then
  eval "$(/opt/homebrew/bin/brew shellenv)"
elif [[ -x /usr/local/bin/brew ]]; then
  eval "$(/usr/local/bin/brew shellenv)"
elif [[ -x /home/linuxbrew/.linuxbrew/bin/brew ]]; then
  eval "$(/home/linuxbrew/.linuxbrew/bin/brew shellenv)"
fi

# User-local bins (where the mise binary itself and other user tools live).
export PATH="$HOME/.local/bin:$HOME/bin:$PATH"

# Blood (https://blood-lang.org), installed by install.sh.
[[ -d "$HOME/.blood/bin" ]] && export PATH="$HOME/.blood/bin:$PATH"

# mise shims — the supported way to expose mise-managed runtimes (node, pnpm,
# …) to non-interactive shells. Prepended so mise wins over system/brew copies.
# .zshrc additionally runs `mise activate zsh` for the interactive cd-hook.
if [[ -d "$HOME/.local/share/mise/shims" ]]; then
  export PATH="$HOME/.local/share/mise/shims:$PATH"
fi

# Let mise read a project's .nvmrc / .node-version. mise ignores them by
# default, so projects that pin Node that way ran ~/.tool-versions' Node.
export MISE_IDIOMATIC_VERSION_FILE_ENABLE_TOOLS=node

# gcloud refuses to run on macOS's /usr/bin/python3 (3.9), which is what it
# finds first once .zshrc re-runs brew shellenv. Point it at a supported one.
if [[ -z "$CLOUDSDK_PYTHON" ]]; then
  for _py in /opt/homebrew/opt/python@3.13/bin/python3.13 \
             "$HOME/.local/share/mise/installs/python/3.13/bin/python3"; do
    [[ -x "$_py" ]] && { export CLOUDSDK_PYTHON="$_py"; break; }
  done
  unset _py
fi

# Secrets (NPM_TOKEN etc). Here rather than .zshrc so non-interactive
# contexts — scripts, hooks, editor tasks — can see them too; .npmrc reads
# ${NPM_TOKEN} at runtime.
[[ -f "$HOME/.secrets" ]] && source "$HOME/.secrets"

# Machine-local additions (Cloudflare WARP certs, cargo env, etc).
# Anything that third-party installers want to drop into .zshenv should go here.
[[ -f ~/.zshenv.local ]] && source ~/.zshenv.local
