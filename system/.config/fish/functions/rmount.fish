function rmount
    set -l repo ~/mnt/Crucial_X9/Backups/restic-backups
    set -l dest ~/restic-view

    if not mountpoint -q ~/mnt/Crucial_X9
        echo "El disco no está montado"
        return 1
    end

    mkdir -p $dest
    cd $dest
    echo "Montado en $dest (Ctrl+C para salir)"
    restic -r $repo --password-file ~/.config/restic/pass mount $dest
end
