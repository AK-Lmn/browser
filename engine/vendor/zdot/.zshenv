# browser terminal shim: run the user's own .zshenv unchanged
[[ -r "${FLISK_ZDOTDIR_ORIG:-$HOME}/.zshenv" ]] && source "${FLISK_ZDOTDIR_ORIG:-$HOME}/.zshenv"
