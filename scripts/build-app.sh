#!/bin/zsh
set -euo pipefail
project_dir="${0:A:h:h}"
source "$project_dir/shared/updates/link-macos-sdk.sh"
cd "$project_dir"
release_version="$(python3 -c 'import json; print(json.load(open("scripts/release.json"))["version"])')"
release_build="$(python3 -c 'import json; print(json.load(open("scripts/release.json"))["build"])')"
version="${PICKLY_VERSION:-$release_version}"
build_number="${PICKLY_BUILD_NUMBER:-$release_build}"
if [[ ! "$version" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' || ! "$build_number" =~ '^[1-9][0-9]*$' ]]; then
    echo "PICKLY_VERSION은 0.1.0 형식, PICKLY_BUILD_NUMBER는 양의 정수여야 합니다." >&2
    exit 1
fi
scratch_root="${PICKLY_SWIFT_SCRATCH_PATH:-$project_dir/.build}"
if [[ "${PICKLY_UNIVERSAL:-0}" == "1" ]]; then
    binaries=()
    for architecture in arm64 x86_64; do
        build_args=(-c release -Xlinker -rpath -Xlinker @executable_path/../Frameworks --arch "$architecture" --scratch-path "$scratch_root/$architecture")
        swift build "${build_args[@]}" "${macos_sdk_link_flags[@]}"
        architecture_bin_dir="$(swift build "${build_args[@]}" --show-bin-path)"
        binaries+=("$architecture_bin_dir/Pickly")
    done
    bin_dir="$scratch_root/universal"
    mkdir -p "$bin_dir"
    lipo -create "${binaries[@]}" -output "$bin_dir/Pickly"
else
    swift build --scratch-path "$scratch_root" -c release -Xlinker -rpath -Xlinker @executable_path/../Frameworks "${macos_sdk_link_flags[@]}"
    bin_dir="$(swift build --scratch-path "$scratch_root" -c release --show-bin-path)"
fi
app_dir="${PICKLY_APP_DIR:-$project_dir/Pickly.app}"
mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources" "$app_dir/Contents/Frameworks"
sparkle_framework="$(find "$scratch_root" -path '*/macos-arm64_x86_64/Sparkle.framework' -type d -print -quit)"
[[ -n "$sparkle_framework" ]] || { echo 'Sparkle framework missing' >&2; exit 1; }
ditto "$sparkle_framework" "$app_dir/Contents/Frameworks/Sparkle.framework"
sparkle_license="$(find "$scratch_root" -path '*/artifacts/sparkle/Sparkle/LICENSE' -type f -print -quit)"
[[ -n "$sparkle_license" ]] || { echo 'Sparkle license missing' >&2; exit 1; }
cp "$sparkle_license" "$app_dir/Contents/Resources/Sparkle-LICENSE"
cp "$project_dir/LICENSE" "$app_dir/Contents/Resources/LICENSE"
cp "$bin_dir/Pickly" "$app_dir/Contents/MacOS/Pickly"
cat > "$app_dir/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Pickly</string>
<key>CFBundleDisplayName</key><string>Pickly</string>
<key>CFBundleExecutable</key><string>Pickly</string>
<key>CFBundleIdentifier</key><string>local.hoon.gallery</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIconFile</key><string>Pickly</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>NSPhotoLibraryUsageDescription</key><string>사진과 영상을 Pickly에 연결하여 미리보고, 별점과 나만의 분류를 별도 CSV로 관리합니다. 선택한 사진·영상의 원본 삭제는 확인 후 진행합니다.</string>
</dict></plist>
PLIST
PICKLY_APP_DIR="$app_dir" PICKLY_APP_VERSION="$version" PICKLY_APP_BUILD="$build_number" PICKLY_PROJECT_ROOT="$project_dir" python3 - <<'PY'
import json, os, pathlib, plistlib
path = pathlib.Path(os.environ['PICKLY_APP_DIR']) / 'Contents/Info.plist'
info = plistlib.loads(path.read_bytes())
info['CFBundleShortVersionString'] = os.environ['PICKLY_APP_VERSION']
info['CFBundleVersion'] = os.environ['PICKLY_APP_BUILD']
info['PicklyDistributionBuild'] = os.environ.get('PICKLY_DISTRIBUTION_BUILD') == '1'
info['SUPublicEDKey'] = (pathlib.Path(os.environ['PICKLY_PROJECT_ROOT']) / 'Resources/UpdatePublicKey.txt').read_text().strip()
cfg = json.loads((pathlib.Path(os.environ['PICKLY_PROJECT_ROOT']) / 'scripts/release.json').read_text())
info['SUFeedURL'] = cfg['feed_url']
info['SUEnableAutomaticChecks'] = True
info['SUAllowsAutomaticUpdates'] = False
info['SUAutomaticallyUpdate'] = False
info['SUScheduledCheckInterval'] = 86400
info['SURequireSignedFeed'] = True
info['SUVerifyUpdateBeforeExtraction'] = True
info['SUSignedFeedFailureExpirationInterval'] = 0
path.write_bytes(plistlib.dumps(info))
PY
swift "$project_dir/shared/icons/render-app-icon.swift" \
    "$project_dir/website/assets/product-icon.svg" "$scratch_root/Pickly.iconset"
iconutil -c icns "$scratch_root/Pickly.iconset" -o "$app_dir/Contents/Resources/Pickly.icns"
if [[ "${PICKLY_DISTRIBUTION_BUILD:-0}" == "1" ]]; then
    uv run --no-project python -B "$project_dir/shared/signing/persistent.py" sign "$project_dir" "$app_dir"
    echo "$app_dir"
    exit 0
fi
if [[ -n "${PICKLY_SIGN_IDENTITY:-}" ]]; then
    signing_identity="$PICKLY_SIGN_IDENTITY"
elif [[ -f "$project_dir/scripts/signing-identity.txt" ]]; then
    signing_identity="$(< "$project_dir/scripts/signing-identity.txt")"
else
    signing_identity="-"
fi
signing_args=(--force --sign "$signing_identity")
if [[ "${PICKLY_DISTRIBUTION_SIGNING:-0}" == "1" ]]; then
    if [[ "$signing_identity" == "-" ]]; then
        echo "배포 서명에는 Developer ID 인증서가 필요합니다." >&2
        exit 1
    fi
    signing_args+=(--options runtime --timestamp --entitlements "$project_dir/scripts/Pickly.entitlements")
else
    signing_args+=(--timestamp=none)
fi
codesign "${signing_args[@]}" "$app_dir"
codesign --verify --deep --strict "$app_dir"
if [[ "$signing_identity" == "-" ]]; then
    echo "개발용 임시 서명: 코드 변경 후 재빌드하면 사진 접근 허용을 다시 요청할 수 있습니다."
    echo "고정된 인증서로 서명하려면 PICKLY_SIGN_IDENTITY를 지정하세요."
fi
echo "$app_dir"
