#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-public}" in
  public) edition=Public ;;
  company) edition=Company ;;
  *) echo 'Usage: scripts/build_dmg.sh [public|company]' >&2; exit 2 ;;
esac
archs='arm64 x86_64'
mkdir -p dist
if [[ ! -d build/Whisper.xcframework ]]; then bash scripts/setup_whisper.sh; fi
command -v xcodegen >/dev/null || { echo 'Install XcodeGen first.' >&2; exit 1; }
xcodegen generate
sign_args=()
if [[ -n ${JUSTSAY_SIGN_IDENTITY:-} ]]; then
  sign_args+=("CODE_SIGN_IDENTITY=$JUSTSAY_SIGN_IDENTITY")
fi
xcodebuild -project JustSay.xcodeproj -scheme "JustSay-$edition" -configuration "$edition" \
  -destination 'generic/platform=macOS' -derivedDataPath "$PWD/build/Derived$edition" \
  ARCHS="$archs" ONLY_ACTIVE_ARCH=NO ${sign_args[@]+"${sign_args[@]}"} build
app="$PWD/build/Derived$edition/Build/Products/$edition/JustSay!.app"
stage="$(mktemp -d "$PWD/build/stage-$edition.XXXXXX")"
trap 'rm -rf -- "$stage"' EXIT
appname='JustSay!.app'
if [[ $edition == Company ]]; then appname='JustSay! Company.app'; fi
ditto "$app" "$stage/$appname"
ln -s /Applications "$stage/Applications"
codesign --verify --deep --strict "$stage/$appname"
hdiutil create -ov -volname "JustSay! $edition" -srcfolder "$stage" -format UDZO "$PWD/dist/JustSay-$edition.dmg"
hdiutil verify "$PWD/dist/JustSay-$edition.dmg"
