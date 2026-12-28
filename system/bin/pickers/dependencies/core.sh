#!/usr/bin/env bash
# Wrapper de menús para los pickers. Noctalia es el único motor soportado.

PICKER_ENGINE="noctalia"

# Timeout opcional en segundos (0 o vacío = sin timeout).
PICKER_TIMEOUT="${PICKER_TIMEOUT:-0}"

_with_timeout() {
  if [[ "$PICKER_TIMEOUT" =~ ^[0-9]+$ && "$PICKER_TIMEOUT" -gt 0 ]]; then
    timeout -k 1 "$PICKER_TIMEOUT" "$@"
  else
    "$@"
  fi
}

rofi_core() {
  local prompt=""
  local mesg=""
  local rofi_args=()

  while [[ $# -gt 0 ]]; do
    case "$1" in
    -p | --prompt)
      prompt="$2"
      shift 2
      ;;
    -mesg)
      mesg="$2"
      shift 2
      ;;
    -w | --width | -m | --mode | -c | --css)
      shift 2
      ;;
    -i | --icons | -N | --no-input | -password | --tofi | --rofi | --noctalia)
      shift
      ;;
    --)
      shift
      rofi_args+=("$@")
      break
      ;;
    *)
      rofi_args+=("$1")
      shift
      ;;
    esac
  done

  _noctalia_run "$prompt" "$mesg"
}

_noctalia_run() {
  local prompt="$1"
  local mesg="$2"

  local label="${prompt:-$mesg}"
  local cmd=(noctalia dmenu)
  [[ -n "$label" ]] && cmd+=(-p "$label")

  _with_timeout "${cmd[@]}"
  local rc=$?

  # 124 = timeout, 137 = SIGKILL tras -k 1: el cliente murió pero el launcher sigue abierto
  if [[ $rc -eq 124 || $rc -eq 137 ]]; then
    noctalia msg panel-close launcher >/dev/null 2>&1
  fi

  return $rc
}
