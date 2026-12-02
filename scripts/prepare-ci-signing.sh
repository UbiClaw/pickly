#!/bin/zsh
set -euo pipefail

# Optional CI-only Developer ID signing. Never export a developer's login keychain.
if [[ -z "${MACOS_CERTIFICATE_P12_BASE64:-}" ]]; then
    if [[ -n "${MACOS_CERTIFICATE_PASSWORD:-}${MACOS_SIGNING_IDENTITY:-}${APPLE_ID:-}${APPLE_APP_PASSWORD:-}${APPLE_TEAM_ID:-}" ]]; then
        echo "서명 Secrets가 일부만 설정되어 있습니다. 인증서도 설정하거나 모두 비워주세요." >&2
        exit 1
    fi
    echo 'PICKLY_SIGN_IDENTITY=-' >> "$GITHUB_ENV"
    exit 0
fi
: "${MACOS_CERTIFICATE_PASSWORD:?Missing certificate password}"
: "${MACOS_SIGNING_IDENTITY:?Missing Developer ID identity}"
: "${APPLE_ID:?Missing notarization Apple ID}"
: "${APPLE_APP_PASSWORD:?Missing notarization app-specific password}"
: "${APPLE_TEAM_ID:?Missing notarization team ID}"
: "${RUNNER_TEMP:?CI runner required}"
: "${GITHUB_ENV:?CI environment required}"

keychain="$RUNNER_TEMP/pickly-signing.keychain-db"
export PICKLY_CI_P12="$RUNNER_TEMP/pickly-signing.p12"
python3 - <<'PY'
import base64, os, pathlib
path = pathlib.Path(os.environ['PICKLY_CI_P12'])
path.write_bytes(base64.b64decode(''.join(os.environ['MACOS_CERTIFICATE_P12_BASE64'].split()), validate=True))
path.chmod(0o600)
PY
keychain_password="$(openssl rand -hex 32)"
security create-keychain -p "$keychain_password" "$keychain"
security set-keychain-settings -lut 21600 "$keychain"
security unlock-keychain -p "$keychain_password" "$keychain"
security import "$PICKLY_CI_P12" -P "$MACOS_CERTIFICATE_PASSWORD" -k "$keychain" -T /usr/bin/codesign
security list-keychains -d user -s "$keychain" "$HOME/Library/Keychains/login.keychain-db"
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$keychain_password" "$keychain" > /dev/null
xcrun notarytool store-credentials Pickly-CI --keychain "$keychain" --apple-id "$APPLE_ID" --password "$APPLE_APP_PASSWORD" --team-id "$APPLE_TEAM_ID" > /dev/null
echo "PICKLY_SIGN_IDENTITY=$MACOS_SIGNING_IDENTITY" >> "$GITHUB_ENV"
echo 'PICKLY_DISTRIBUTION_SIGNING=1' >> "$GITHUB_ENV"
echo 'PICKLY_NOTARY_PROFILE=Pickly-CI' >> "$GITHUB_ENV"
echo "PICKLY_NOTARY_KEYCHAIN=$keychain" >> "$GITHUB_ENV"
