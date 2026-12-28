## .doots

linux dotfiles managed with [GNU Stow](https://www.gnu.org/software/stow/).

### Install

Needs [GNU Stow](https://www.gnu.org/software/stow/). The configs are for
[fish](https://fishshell.com/), [tmux](https://github.com/tmux/tmux),
[starship](https://starship.rs/) and Neovim; `tmux-sessionizer` needs
[fzf](https://github.com/junegunn/fzf).

```sh
git clone https://github.com/wonbyte/.doots ~/.doots
cd ~/.doots
./install.sh
```

### Neovim requirements

- Neovim 0.12 or later
- `git`, `curl`, `tar`, `gzip`, `unzip`, `make` and a C compiler
- [`tree-sitter` CLI](https://github.com/tree-sitter/tree-sitter) 0.26.1 or
  later (not from npm), to build the parsers
- [ripgrep](https://github.com/BurntSushi/ripgrep), for search in Telescope
- `inotifywait` (the package `inotify-tools`), so language servers see
  file changes made outside Neovim
- A [Nerd Font](https://www.nerdfonts.com/) in the terminal (also for tmux)
- Go and npm, for the tools that Mason installs with them (`gopls`,
  `goimports`, `json-lsp`)

### Structure

| Directory | Config |
|-----------|--------|
| `bin` | Scripts (`~/.local/bin`) |
| `fish` | Fish shell |
| `nvim` | Neovim |
| `starship` | Starship prompt |
| `tmux` | tmux |
