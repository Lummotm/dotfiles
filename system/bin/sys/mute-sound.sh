#!/usr/bin/env bash

set -u

# Altavoz laptop
SPEAKER="alsa_output.pci-0000_04_00.6.analog-stereo"

# PipeWire's PulseAudio compatibility server can be ready before the
# hardware sinks have been created.  Wait for the sink itself, not just for
# `pactl info`, otherwise this can race with the session startup.
for _ in {1..60}; do
    if pactl get-sink-volume "$SPEAKER" &>/dev/null; then
        break
    fi
    sleep 0.5
done

if ! pactl get-sink-volume "$SPEAKER" &>/dev/null; then
    notify-send "Audio" "No se encontró el altavoz interno al arrancar" \
        -i audio-volume-muted -t 3000
    exit 1
fi

if pactl set-sink-mute "$SPEAKER" true &&
    pactl set-sink-volume "$SPEAKER" 0%; then
    notify-send "Altavoces Internos" "Silenciados y volumen a 0%" \
        -i audio-volume-muted -t 2000
else
    notify-send "Audio" "No se pudo silenciar el altavoz interno" \
        -i audio-volume-muted -t 3000
    exit 1
fi
