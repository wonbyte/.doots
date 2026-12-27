#!/usr/bin/env bash
set -euo pipefail

# Packages to stow. Each one is symlinked into $HOME via GNU Stow.
folders=(bin fish nvim starship tmux)

DOTFILES="${HOME}/.doots"

command -v stow >/dev/null || {
    echo "Error: GNU Stow is not installed." >&2
    exit 1
}

if [[ ! -d "$DOTFILES" ]]; then
    echo "Error: $DOTFILES does not exist." >&2
    exit 1
fi

# Make sure these exist as real directories, so Stow links the files
# inside them instead of linking the whole directory.
mkdir -p "${HOME}/.local/bin" "${HOME}/.config"

cd "$DOTFILES"

# Stow stops when a regular file is already at the place of a link. fish
# makes ~/.config/fish/config.fish the first time it starts, so this is
# the usual state on a new machine. Move such a file to a backup name.
# A link is left for Stow: it knows which links are its own.
backup_conflicts() {
    local folder="$1" src target backup
    while IFS= read -r -d '' src; do
        target="${HOME}/${src#"$folder"/}"
        [[ -e "$target" && ! -L "$target" ]] || continue
        # Same file: it is reached through a directory link from Stow.
        [[ "$target" -ef "$src" ]] && continue
        if [[ -d "$target" ]]; then
            echo "Error: $target is a directory. Move it away first." >&2
            exit 1
        fi
        backup="${target}.bak.$(date +%Y%m%d%H%M%S)"
        mv -- "$target" "$backup"
        echo "Moved existing file $target to $backup"
    done < <(find "$folder" \( -type f -o -type l \) -print0)
}

for folder in "${folders[@]}"; do
    if [[ ! -d "$folder" ]]; then
        echo "Warning: '$folder' not found in $DOTFILES. Skipping." >&2
        continue
    fi

    backup_conflicts "$folder"

    # -R (restow) = unstow then stow, which also prunes stale links.
    stow -R -t "$HOME" "$folder"
done

echo "Stow operations completed successfully."
