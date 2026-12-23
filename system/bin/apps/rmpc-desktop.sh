#!/usr/bin/env bash
rmpc rescan
rmpc update
# talis --start-minimized &
exec kitty --class=rmpc --title=rmpc rmpc
