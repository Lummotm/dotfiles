if not status is-interactive
    return
end

# PATH
fish_add_path -g $HOME/.cargo/bin $HOME/.local/bin

set -gx RESTIC_PASSWORD_FILE $HOME/.config/restic/pass

# Variables de entorno globales
if type -q nvim
    set -gx EDITOR nvim
    set -gx MANPAGER 'nvim +Man!'
end
set -gx YT_X_FZF_OPTS "--color=bg:-1,bg+:-1,gutter:-1,hl:#5f87af,hl+:#5fd7ff,prompt:#d7005f,pointer:#af5fff,marker:#87ff00,border:#262626"

if type -q zen-browser
    set -gx BROWSER zen-browser
else if type -q firefox
    set -gx BROWSER firefox
end

# Key bindings (vi mode). Ctrl+F is bound in fish_user_key_bindings.
set -g fish_key_bindings fish_vi_key_bindings

# fzf key bindings
if type -q fzf_key_bindings
    fzf_key_bindings
end

# Starship prompt
if type -q starship
    starship init fish | source
end

# Zoxide initialization
if type -q zoxide
    zoxide init fish | source
end
