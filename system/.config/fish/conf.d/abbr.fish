# Abreviaturas rápidas
abbr vim  nvim
abbr vi   nvim
abbr n    nvim

abbr gc   'git commit -m'
abbr gp   'git push -u origin main'

abbr lg "lazygit"
abbr oo " cd ~/Documents/Obsidian/ && nvim"
abbr ot "cd ~/Documents/Obsidian/00\ -\ todo && nvim inbox.md"
abbr sn "~/bin/sys/sync-git.sh ~/Documents/Obsidian/"
abbr wiki  'wikiman'

abbr yayf "yay -Slq | fzf --multi --preview 'yay -Sii {1}' --preview-window=down:75% | xargs -ro yay -S"

# Print en blanco y negro una vez
abbr printbn "lp -d ENVY_4500 -o sides=two-sided-long-edge -o ColorModel=Gray"

abbr a "zi"

abbr py "python3"

abbr mg "media-grabber"

abbr mount-user "sudo mount -o uid=$(id -u),gid=$(id -g),umask=000"

abbr matlab "sudo systemctl start docker && distrobox enter  matlab -- clear && ~/.local/MATLAB/R2025b/bin/matlab -nodesktop"
abbr pkgadd  "~/dotfiles/install/modules/packages.sh add --section=misc"
abbr pkgaddf "yay -Slq | fzf --multi --preview 'yay -Sii {1}' --preview-window=down:75% | xargs -ro ~/dotfiles/install/modules/packages.sh add --section=misc"
abbr pkgrm   "~/dotfiles/install/modules/packages.sh del"
abbr pkgrmf  "yay -Qq | fzf --multi --preview 'yay -Qi {1}' --preview-window=down:75% | xargs -ro $HOME/dotfiles/install/modules/packages.sh del"
abbr pkgdiff "~/dotfiles/install/modules/packages.sh diff"
abbr pkgsync "~/dotfiles/install/modules/packages.sh sync"
abbr pkgkey  "~/dotfiles/install/modules/packages.sh keyring"
abbr pkgupdate "~/dotfiles/install/modules/packages.sh update"

abbr svcapply   "~/dotfiles/install/modules/services.sh apply"
abbr svcstatus  "~/dotfiles/install/modules/services.sh status"
abbr portsapply "~/dotfiles/install/modules/ports.sh apply"
abbr portsstatus "~/dotfiles/install/modules/ports.sh status"
abbr netapply   "~/dotfiles/install/modules/network.sh apply"
abbr netstatus  "~/dotfiles/install/modules/network.sh status"

abbr update-grub "sudo grub-mkconfig -o /boot/grub/grub.cfg"


# Install abbr
abbr fbin "pacman -F"
