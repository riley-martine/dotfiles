#!/usr/bin/env bash
set -euo pipefail

# This script detects differences between git-versioned config and the local system.
# It offers options for what to do about them.
# It is called without arguments.

# TODO allowed patch for e.g. work starship.toml
# TODO something about WIZARD and other symlinks
# TODO merge tomls for work starship

declare -A dotfiles
dotfiles=(
    ["$HOME/.zshenv"]=".zshenv"

    ["$HOME/.tmux.conf"]="tmux/.tmux.conf"
    ["$HOME/.config/tmux/"]="tmux/config"

    ["$HOME/.vim/vimrc"]="vim/vimrc"
    ["$HOME/.vim/syntax/"]="vim/syntax"
    ["$HOME/.vim/customsnippets/"]="vim/customsnippets"


    ["$HOME/.vale.ini"]="vale/.vale.ini"
    ["$HOME/.shellcheckrc"]="shellcheck/.shellcheckrc"

    ["$HOME/.config/starship.toml"]="starship/starship.toml"

    ["$HOME/.config/atuin/config.toml"]="atuin/config.toml"

    ["$HOME/.gitconfig"]="git/.gitconfig"
    ["$HOME/.config/git/gitignore"]="git/config/gitignore"
    ["$HOME/.config/git/tokyonight.gitconfig"]="git/config/tokyonight.gitconfig"
    ["$HOME/.config/git/gitmessage"]="git/config/gitmessage"
    ["$HOME/.config/pre-commit/config-personal.yaml"]="git/pre-commit-config.yaml"
    ["$HOME/.config/pre-commit/config-work.yaml"]="git/pre-commit-config-work.yaml"
    ["$HOME/.config/git/hooks/pre-commit"]="git/global-pre-commit-hook"

    ["$HOME/.config/iterm2/tokyonight_day.itermcolors"]="iterm2/tokyonight_day.itermcolors"
    ["$HOME/.config/iterm2/tokyonight_night.itermcolors"]="iterm2/tokyonight_night.itermcolors"
    ["$HOME/.config/iterm2/com.googlecode.iterm2.plist"]="iterm2/com.googlecode.iterm2.plist"

    ["$HOME/.config/bat/"]="bat/config/"
    ["$HOME/.config/fzf/"]="fzf/config"
    ["$HOME/.config/eza/"]="eza/config"

    ["$HOME/Library/Application Support/Sublime Text/Packages/User/Preferences.sublime-settings"]="sublime/Preferences.sublime-settings"

    ["$HOME/.config/ripgreprc"]="ripgreprc"

    ["$HOME/.config/yamllint/config"]="yamllint_config.yaml"

    ["$HOME/.config/fish/fish_plugins"]="fish/config/fish_plugins"
    ["$HOME/.config/fish/config.fish"]="fish/config/config.fish"
    ["$HOME/.config/fish/themes/"]="fish/config/themes"
    ["$HOME/.config/fish/functions/jenv.fish"]="fish/config/functions/jenv.fish"

    ["$HOME/Library/Application Support/ruff/pyproject.toml"]="ruff/pyproject.toml"

    ["$HOME/Library/Application Support/Firefox/Profiles/ij2g5m1a.default-release/chrome/"]="firefox/chrome"

    ["$HOME/.hammerspoon/init.lua"]="hammerspoon/init.lua"

    ["$HOME/.config/mpv/mpv.conf"]="mpv/mpv.conf"

    ["$HOME/Documents/Tokyonight Day.terminal"]="terminal.app/Tokyonight Day.terminal"

    ["$HOME/.config/python/global-requirements.txt"]="python/global-requirements.txt"

    ["$HOME/bin/"]="bin"

    ["$HOME/.local/share/update.d/"]="update.d"

    # AGENTS.md includes private agents-shared.extra.md content; neither is mirrored.
    ["$HOME/.agents/Makefile"]="agents/Makefile"
    ["$HOME/.agents/agents-shared.md"]="agents/agents-shared.md"
    ["$HOME/.agents/.lvimrc"]="agents/.lvimrc"
    ["$HOME/.agents/.gitignore"]="agents/.gitignore"

    # ~/.claude/settings.json is deliberately absent: it mixes global settings
    # with machine-specific ones, so it can't be compared as a whole file.
    # claude/settings-check.sh handles it, and runs at the end of this script.
    ["$HOME/.claude/CLAUDE.md"]="claude/CLAUDE.md"
    ["$HOME/.claude/hooks/"]="claude/hooks"

    ["$HOME/Library/LaunchAgents/local.upgrade-claude-code.plist"]="launchd/local.upgrade-claude-code.plist"
)

# Compare two files to see if they match
function compare_file {
    local LOCAL="$1"
    local GIT="$2"

    if ! [ -f "$LOCAL" ]; then
        echo "=================================================================================="
        echo "Local dotfile does not exist: $LOCAL" >&2
        return 1
    fi

    if ! [ -f "$GIT" ]; then
        echo "=================================================================================="
        # TODO doesn't work in tmux scrollback
        echo "$GIT does not exist. Run:" >&2
        printf " cp \033]8;;file://%s\033\\%s\033]8;;\033\\ %s\n" "$LOCAL" "$LOCAL" "$GIT"
        return 0
    fi

    if diff -u --ignore-trailing-space --ignore-blank-lines --strip-trailing-cr "$(realpath "$LOCAL")" "$GIT" | delta --pager cat --width "$(tput cols)"; then
        # echo "EQUAL: $LOCAL $GIT"
        return 0
    fi

    echo "=================================================================================="
    echo "edit files:"
    echo "  vimdiff '$LOCAL' '$GIT'"
    echo "clobber local:"
    echo " command cp '$GIT' '$LOCAL'"
    echo "clobber remote:"
    echo " command cp '$LOCAL' '$GIT'"
}

# Recurse
function compare_maybe_dir {
    local LOCAL GIT
    LOCAL="$(echo "$1" | tr -s /)"
    GIT="$(echo "$2" | tr -s /)"

    if ! [ -e "$LOCAL" ]; then
        echo "=================================================================================="
        echo "Expected dotfile does not exist: $LOCAL" >&2
        echo "add to local:"
        if ! [ -d "$(dirname "$LOCAL")" ]; then
            printf " mkdir -p \"%s\" &&" "$(dirname "$LOCAL")"
        fi
        echo " command cp $GIT $LOCAL"
        return
    fi

    if [ -f "$LOCAL" ]; then
        compare_file "$LOCAL" "$GIT"
        return
    fi

    if [ -d "$LOCAL" ]; then
        local -A seen
        for local_maybe_dir in "$LOCAL"/*; do
            local final
            final="$(basename "$local_maybe_dir")"
            seen["$final"]=1
            compare_maybe_dir "$local_maybe_dir" "${GIT}/${final}"
        done
        for git_maybe_dir in "$GIT"/*; do
            local final
            final="$(basename "$git_maybe_dir")"
            [ -n "${seen[$final]:-}" ] && continue
            compare_maybe_dir "${LOCAL}/${final}" "$git_maybe_dir"
        done
        return
    fi

    echo "This should never happen" >&2
    return 1
}



for local in "${!dotfiles[@]}"; do
    compare_maybe_dir "$(echo "$local" | tr -s /)" "${dotfiles[$local]}"
done

# All my fish configs are in the form 30_pyenv.fish
# So we can exclude the ones created by fish_plugins
declare -A fish_confs
for config in "$HOME/.config/fish/conf.d"/* fish/config/conf.d/*; do
    name="$(basename "$config")"
    [[ $name =~ ^[0-9]{2} ]] && fish_confs["$name"]=1
done
for name in "${!fish_confs[@]}"; do
    compare_maybe_dir "$HOME/.config/fish/conf.d/$name" "fish/config/conf.d/$name"
done

./claude/settings-check.sh || true

# TODO add "--install" flag
