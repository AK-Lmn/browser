# browser terminal shim: run the user's own .zlogin unchanged
[[ -r "${FLISK_ZDOTDIR_ORIG:-$HOME}/.zlogin" ]] && source "${FLISK_ZDOTDIR_ORIG:-$HOME}/.zlogin"
