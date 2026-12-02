#!/usr/bin/env bash
# Descargas de Smalti.dmg por versión (DMG, Homebrew y actualizaciones de Sparkle), desde GitHub.
# Uso: scripts/release/downloads.sh [--json]. Solo lee datos públicos del repo.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=/dev/null
source "$here/lib.sh"
gh api --paginate --slurp "repos/$RELEASE_REPO/releases" | python3 -I "$here/downloads.py" "$@"
