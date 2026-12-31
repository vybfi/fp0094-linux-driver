#!/usr/bin/env bash
# uninstall.sh — roll back the fp0094 driver stack and remove installed rules.
# Thin wrapper around install.sh --uninstall. Invoked through bash so it does
# not depend on the execute bit being set.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec bash "$SCRIPT_DIR/install.sh" --uninstall "$@"
