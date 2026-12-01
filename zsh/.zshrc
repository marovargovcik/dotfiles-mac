# Interactive shell only; PATH and other environment live in .zprofile.

# Started in a folder that's gone, zsh sets PWD to ".". A tmux server started
# from a folder deleted later starts every new pane there, whatever -c says.
if [[ $PWD != /* || ! -d $PWD ]]; then
  print -u2 "zsh: started in a folder that no longer exists, so in ~ instead. If this is a tmux pane, the tmux server's folder may be gone: tmux kill-server, then tt up."
  cd ~
fi

# powerlevel10k (init,theme,config)
if [[ -r "${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-${(%):-%n}.zsh" ]]; then
  source "${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-${(%):-%n}.zsh"
fi
source $HOMEBREW_PREFIX/share/powerlevel10k/powerlevel10k.zsh-theme
[[ ! -f ~/.p10k.zsh ]] || source ~/.p10k.zsh

# history
HISTSIZE=200000
SAVEHIST=200000
setopt APPEND_HISTORY HIST_IGNORE_SPACE HIST_IGNORE_DUPS EXTENDED_HISTORY

# zsh plugins
source $HOMEBREW_PREFIX/share/zsh-autosuggestions/zsh-autosuggestions.zsh
source $HOMEBREW_PREFIX/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh
source $HOMEBREW_PREFIX/opt/zsh-vi-mode/share/zsh-vi-mode/zsh-vi-mode.plugin.zsh
source $HOMEBREW_PREFIX/share/zsh-history-substring-search/zsh-history-substring-search.zsh

# zsh-history-substring-search bindings
bindkey -M vicmd 'k' history-substring-search-up
bindkey -M vicmd 'j' history-substring-search-down

# fzf: zsh-vi-mode resets keybindings on its (deferred) init, so bind after it.
zvm_after_init_commands+=('source <(fzf --zsh)')

# Nested shells inherit PATH from .zprofile but not shell functions.
command -v nvm >/dev/null || { [ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh"; }

# completions: brew's and docker-cli's
FPATH="$HOMEBREW_PREFIX/share/zsh/site-functions:$HOME/.docker/completions:$FPATH"
autoload -Uz compinit
compinit

# Aliases and zoxide after everything sourced above: zsh expands aliases while
# parsing, so an earlier `alias cd=z` or `alias cat=bat` leaks into the
# functions nvm defines.
alias ls='eza'
alias ll='eza -lh'
alias la='eza -lha'
alias lt='eza --tree'
alias cat='bat'
alias lg='lazygit'

# zoxide last: it wraps cd, and later inits win.
eval "$(zoxide init zsh)"
alias cd='z'
