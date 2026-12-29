#!/usr/bin/env bash
set -euo pipefail

# Packages to stow. Each one is symlinked into $HOME via GNU Stow.
folders=(bin fish nvim starship tmux)

# Always the repo that this script is in. $DOTFILES from the environment is
# not used: config.fish sets it to ~/.doots, so the script in a different
# clone would link the files of ~/.doots. readlink -f: the script also
# works when it is started through a link to it.
DOTFILES="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd -P)"

command -v stow >/dev/null || {
    echo "Error: GNU Stow is not installed." >&2
    exit 1
}

cd "$DOTFILES"

# Stow stops when a regular file is already at the place of a link. fish
# makes ~/.config/fish/config.fish the first time it starts, so this is
# the usual state on a new machine. Such a file is moved to a backup name.
#
# First find all these files and change nothing. If there is a conflict
# that a backup cannot solve, stop here: no file is moved, and no link is
# made.
home="${HOME%/}"
conflicts=()

fail() {
    echo "Error: $*" >&2
    echo "Nothing was changed." >&2
    exit 1
}

# Verify directories that must exist as real directories are not foreign
# symlinks or non-directories before we modify anything. A symlink pointing
# into this repo (from a previous manual `stow fish` or `stow bin`) is
# allowed here and unfolded by `stow -D` + `mkdir -p` below.
real_dirs=(
    "${home}/.local"
    "${home}/.local/bin"
    "${home}/.config"
    "${home}/.config/fish"
)
for d in "${real_dirs[@]}"; do
    if [[ -L "$d" ]]; then
        [[ "$(readlink -m -- "$d")" == "$(pwd -P)"/* ]] && continue
        fail "$d is a link to a different place." \
            "Remove the link, then run this script again."
    elif [[ -e "$d" && ! -d "$d" ]]; then
        fail "$d is not a directory." \
            "Move it away, then run this script again."
    fi
done

find_conflicts() {
    local folder="$1" src rel target dir rest
    while IFS= read -r -d '' src; do
        rel="${src#"$folder"/}"
        target="${home}/${rel}"

        # Our file is there already, through a link from Stow.
        [[ "$target" -ef "$src" ]] && continue

        # A directory on the way that is a link goes to a different place
        # (an older dotfiles repo, for example). Do not move files there.
        dir="$home"
        rest="$rel"
        while [[ "$rest" == */* ]]; do
            dir+="/${rest%%/*}"
            rest="${rest#*/}"
            if [[ -L "$dir" ]]; then
                [[ "$(readlink -m -- "$dir")" == "$(pwd -P)"/* ]] && continue
                fail "$dir is a link to a different place." \
                    "Remove the link, then run this script again."
            fi
            [[ -e "$dir" && ! -d "$dir" ]] && fail "$dir is not a directory." \
                "Move it away, then run this script again."
        done

        if [[ -L "$target" ]]; then
            # An old link into this repo is left for Stow. The dry run below
            # stops the script if Stow cannot replace it.
            [[ "$(readlink -m -- "$target")" == "$(pwd -P)"/* ]] && continue
            fail "$target is a link to a different place." \
                "Remove the link, then run this script again."
        fi
        [[ -e "$target" ]] || continue
        [[ -d "$target" ]] && fail "$target is a directory. Move it away," \
            "then run this script again."
        conflicts+=("$target")
    done < <(find "$folder" \( -type f -o -type l \) -print0)
}

present=()
for folder in "${folders[@]}"; do
    if [[ ! -d "$folder" ]]; then
        echo "Warning: '$folder' not found in $DOTFILES. Skipping." >&2
        continue
    fi
    present+=("$folder")
    find_conflicts "$folder"
done

[[ ${#present[@]} -gt 0 ]] || fail "No stow packages found in $DOTFILES."

# Let Stow check the same thing with a dry run (-n). It refuses links that
# it did not make, for example an absolute link into this repo. --adopt only
# tells the dry run that the regular files found above are not a problem.
# -d overrides any $STOW_DIR in the environment or --dir in ~/.stowrc.
if ! out="$(stow -n --adopt -S -d "$DOTFILES" -t "$HOME" "${present[@]}" 2>&1)"; then
    echo "$out" >&2
    fail "Stow cannot replace the files or links above." \
        "Move them away, then run this script again."
fi

stamp="$(date +%Y%m%d%H%M%S)"
for target in "${conflicts[@]}"; do
    backup="${target}.bak.${stamp}"
    suffix=1
    while [[ -e "$backup" || -L "$backup" ]]; do
        backup="${target}.bak.${stamp}.${suffix}"
        ((suffix++))
    done
    mv -- "$target" "$backup"
    echo "Moved existing file $target to $backup"
done

# Unstow first (pruning stale links and unfolding any previously folded
# ~/.config/fish or ~/.local/bin symlinks), then ensure those directories
# exist as real directories before stowing so Stow links individual files
# inside them instead of folding the whole directory.
for folder in "${present[@]}"; do
    stow -D -d "$DOTFILES" -t "$HOME" "$folder"
done
mkdir -p "${HOME}/.local/bin" "${HOME}/.config" "${HOME}/.config/fish"
stow -S -d "$DOTFILES" -t "$HOME" "${present[@]}"

echo "Stow operations completed successfully."
