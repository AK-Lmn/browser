# browser terminal shim: load the user's own .zshrc, then keep the prompt plain.
# Powerline-style prompts need a patched font that this pane does not ship, so they would show as empty boxes.
[[ -r "${FLISK_ZDOTDIR_ORIG:-$HOME}/.zshrc" ]] && source "${FLISK_ZDOTDIR_ORIG:-$HOME}/.zshrc"
ZDOTDIR="${FLISK_ZDOTDIR_ORIG:-$HOME}"; unset FLISK_ZDOTDIR_ORIG
if [[ -z "$FLISK_TERM_FANCY_PROMPT" ]]; then
  _flisk_plain_prompt() { PROMPT='%F{blue}%~%f %F{green}%#%f '; RPROMPT=''; RPS1=''; }
  precmd_functions+=(_flisk_plain_prompt)
fi
