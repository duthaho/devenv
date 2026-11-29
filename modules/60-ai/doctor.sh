#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
command -v node >/dev/null 2>&1 || { echo 'FAIL 60-ai: Node >=22.20 MISSING'; exit 1; }
exec node "$HERE/manage.cjs" doctor
