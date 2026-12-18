#!/usr/bin/env bash
# Compatibilidad con el script anterior: delega en el cliente autónomo.
# Uso: sudo ./scripts/tether-usb.sh   (equivale a: ./scripts/iostether tether)
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
exec "$SCRIPT_DIR/iostether" tether "$@"
