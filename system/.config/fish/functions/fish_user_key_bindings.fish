function __zoxide_zi_repaint --description 'Interactive zoxide jump and repaint prompt'
    zi
    commandline -f repaint
end

function fish_user_key_bindings
    bind -M insert \cf __zoxide_zi_repaint
end
