# browser terminal shim: run the user's own .zprofile unchanged
[[ -r "${FLISK_ZDOTDIR_ORIG:-$HOME}/.zprofile" ]] && source "${FLISK_ZDOTDIR_ORIG:-$HOME}/.zprofile"
