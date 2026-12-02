#!/bin/zsh
set -euo pipefail
project_dir="${0:A:h:h}"
cd "$project_dir"

# Public updates and local distribution builds use the same pinned certificate.
if [[ -n "${PICKLY_NOTARY_PROFILE:-}" || "${PICKLY_DISTRIBUTION_SIGNING:-0}" == "1" ]]; then
    echo "The pinned signing identity must be used for updates." >&2
    exit 1
fi
export PICKLY_UNIVERSAL=1
export PICKLY_DISTRIBUTION_BUILD=1
export PICKLY_VERSION="${PICKLY_VERSION:-$(python3 -c 'import json; print(json.load(open("scripts/release.json"))["version"])')}"
./scripts/build-app.sh

app_dir="$project_dir/Pickly.app"
lipo "$app_dir/Contents/MacOS/Pickly" -verify_arch arm64 x86_64
dist_dir="$project_dir/dist"
mkdir -p "$dist_dir"
archive_name="Pickly-${PICKLY_VERSION}-macOS-universal.zip"
archive="$dist_dir/$archive_name"
ditto -c -k --sequesterRsrc --keepParent "$app_dir" "$archive"


./scripts/build-dmg.sh "$app_dir"
dmg_name="Pickly-v${PICKLY_VERSION}.dmg"
dmg="$dist_dir/$dmg_name"
hdiutil verify "$dmg"

cp "$project_dir/docs/RELEASE_NOTES.md" "$dist_dir/RELEASE_NOTES.md"

cd "$dist_dir"
shasum -a 256 "$archive_name" > "$archive_name.sha256"
shasum -a 256 "$dmg_name" > "$dmg_name.sha256"
echo "Release: $archive"
echo "Installer: $dmg"
