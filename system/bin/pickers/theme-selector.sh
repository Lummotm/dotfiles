#!/usr/bin/env bash

THEMES_DIR="$HOME/dotfiles/themes"
THEME_SELECTOR="$HOME/bin/ui/theme-selector.sh"
CURRENT_FILE="$HOME/.cache/theme-selector/current"

source "$HOME/bin/pickers/dependencies/core.sh"

if [ ! -d "$THEMES_DIR" ]; then
    notify-send "Error" "No se encontró el directorio de temas."
    exit 1
fi

current_theme=""
if [ -f "$CURRENT_FILE" ]; then
    IFS= read -r current_theme <"$CURRENT_FILE" || true
fi

themes_list=$(
    find "$THEMES_DIR" -maxdepth 1 -mindepth 1 -type d -printf '%f\n' |
        while IFS= read -r theme; do
            if [ "$theme" = "$current_theme" ]; then
                printf '[ %s ]\n' "$theme"
            else
                printf '%s\n' "$theme"
            fi
        done
)

CHOICE=$(echo "$themes_list" | rofi_core -w "30ch" -p "󰏘 Tema:" -c 'listview {lines: 6;}')
CHOICE="${CHOICE#\[ }"
CHOICE="${CHOICE% \]}"

if [[ -n "$CHOICE" ]]; then
    "$THEME_SELECTOR" --theme "$CHOICE"
fi
