#!/usr/bin/env bash
source "$HOME/bin/lib/compositor.sh"

EXTERNAL="HDMI-A-1"
INTERNAL="eDP-1"

if [[ "$1" == "startup" ]]; then
    if compositor_has_output "$EXTERNAL"; then
        compositor_set_output "$INTERNAL" off
    fi
else
    compositor_power_off_monitors
fi
