#!/usr/bin/env bash
# Install and start DeskLink using a signed HAP and a connected device.
set -e -o pipefail

PROJECT="$(cd "$(dirname "$0")" && pwd)"
HDC="${HDC:-hdc}"
HAP="${HAP:-$PROJECT/entry/build/default/outputs/default/entry-default-signed.hap}"
TARGET="${HDC_TARGET:-}"
INSTALL=1

while [ "$#" -gt 0 ]; do
  case "$1" in
    --no-install) INSTALL=0; shift ;;
    --device|--hap)
      if [ "$#" -lt 2 ]; then
        echo "Missing value for $1" >&2
        exit 2
      fi
      if [ "$1" = "--device" ]; then TARGET="$2"; else HAP="$2"; fi
      shift 2
      ;;
    -h|--help)
      echo "Usage: bash harmonyos/run.sh [--device TARGET] [--hap SIGNED_HAP] [--no-install]"
      echo "Environment: HDC, HDC_TARGET, HAP"
      exit 0
      ;;
    *) echo "Unknown argument: $1" >&2; exit 2 ;;
  esac
done

command -v "$HDC" >/dev/null || { echo "Set HDC to the DevEco Studio hdc executable." >&2; exit 1; }
if [ -z "$TARGET" ]; then
  targets="$("$HDC" list targets | tr -d '\r' | sed '/^$/d; /^\[Empty\]$/d')"
  if [ -z "$targets" ]; then
    echo "No HarmonyOS device found." >&2
    exit 1
  fi
  if [[ "$targets" == *$'\n'* ]]; then
    echo "Multiple devices found. Pass --device TARGET." >&2
    exit 1
  fi
  TARGET="$targets"
fi

if [ "$INSTALL" -eq 1 ]; then
  [ -f "$HAP" ] || { echo "Signed HAP not found: $HAP" >&2; exit 1; }
  "$HDC" -t "$TARGET" install -r "$HAP"
fi
"$HDC" -t "$TARGET" shell aa start -b com.shishibits.ruidesk -m entry -a ControllerAbility
