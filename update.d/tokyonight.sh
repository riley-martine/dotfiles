#!/usr/bin/env bash

set -euo pipefail

base='https://raw.githubusercontent.com/folke/tokyonight.nvim/main/extras'
fetch() { curl --fail --silent --show-error --location "$base/$1" --output "$2"; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

mkdir -p ~/.config/fzf
for v in day night; do
  mkdir -p ~/.config/eza/tokyonight_$v
  fetch iterm/tokyonight_$v.itermcolors ~/.config/iterm2/tokyonight_$v.itermcolors
  fetch tmux/tokyonight_$v.tmux ~/.config/tmux/tokyonight_$v.tmux
  fetch eza/tokyonight_$v.yml ~/.config/eza/tokyonight_$v/theme.yml
  fetch sublime/tokyonight_$v.tmTheme ~/.config/bat/themes/tokyonight_$v.tmTheme
  fetch sublime/tokyonight_$v.tmTheme "$HOME/Library/Application Support/Sublime Text/Packages/Tokyonight/tokyonight_$v.tmTheme"
  fetch fzf/tokyonight_$v.sh "$tmp/fzf_$v.sh"
  fetch delta/tokyonight_$v.gitconfig "$tmp/delta_$v.gitconfig"
  fetch fish/tokyonight_$v.fish "$tmp/fish_$v.fish"
  fetch lua/tokyonight_$v.lua "$tmp/lua_$v.lua"

  # Upstream ships `export FZF_DEFAULT_OPTS="$FZF_DEFAULT_OPTS \ ... "`; FZF_DEFAULT_OPTS_FILE wants bare options.
  sed -e 1d -e '$d' -e 's/ *\\$//' "$tmp/fzf_$v.sh" > ~/.config/fzf/tokyonight_$v
done

for v in day night; do
  sed "s/^\[delta\]/[delta \"tokyonight-$v\"]/" "$tmp/delta_$v.gitconfig"
done > ~/.config/git/tokyonight.gitconfig

dump_fish_theme() { fish --no-config -c 'source $argv[1]; fish_config theme dump' "$1"; }
{
  echo "# name: 'Tokyo Night'"
  echo '[light]'
  dump_fish_theme "$tmp/fish_day.fish"
  echo '[dark]'
  dump_fish_theme "$tmp/fish_night.fish"
} > ~/.config/fish/themes/tokyonight.theme

# Top-level palette entries are the two-space-indented `name = "#rrggbb"` lines.
lua_palette() { sed -nE 's/^  ([a-z0-9_]+) = "(#[0-9a-fA-F]{6})",?$/\1 \2/p' "$1" | sort; }
ff_profile=$(sed -n 's|^Default=\(Profiles/.*\)|\1|p' "$HOME/Library/Application Support/Firefox/profiles.ini" | head -1)
mkdir -p "$HOME/Library/Application Support/Firefox/$ff_profile/chrome"
{
  echo ':root {'
  join <(lua_palette "$tmp/lua_day.lua") <(lua_palette "$tmp/lua_night.lua") |
    awk '{ gsub("_", "-", $1); printf "  --tn-%s: light-dark(%s, %s);\n", $1, $2, $3 }'
  echo '}'
} > "$HOME/Library/Application Support/Firefox/$ff_profile/chrome/tokyonight.css"

bat cache --build
