#!/bin/zsh
set -euo pipefail
project_dir="${0:A:h:h}"
tools_dir="$project_dir/.build/dmg-tools"
if [[ ! -x "$tools_dir/bin/python" ]]; then
    python3 -m venv "$tools_dir"
fi
if ! "$tools_dir/bin/python" - <<'PY'
from importlib.metadata import PackageNotFoundError, version
import sys
try:
    ready = version('dmgbuild') == '1.6.7' and version('ds-store') == '1.3.3' and version('mac-alias') == '2.2.3'
except PackageNotFoundError:
    ready = False
sys.exit(0 if ready else 1)
PY
then
    "$tools_dir/bin/python" -m pip install --disable-pip-version-check -r "$project_dir/scripts/dmg-requirements.txt"
fi
exec "$tools_dir/bin/python" "$project_dir/scripts/build-dmg.py" "${1:-$project_dir/Pickly.app}"
