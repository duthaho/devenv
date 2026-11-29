#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ "${DEVENV_SKIP_NPM_INSTALL:-0}" = 1 ]; then
  echo '60-ai: skipped (DEVENV_SKIP_NPM_INSTALL=1)'
  exit 0
fi
command -v node >/dev/null 2>&1 || { echo '60-ai: Node >=22.20 required; install Node via 30-toolchains' >&2; exit 1; }
exec node "$HERE/manage.cjs" install
