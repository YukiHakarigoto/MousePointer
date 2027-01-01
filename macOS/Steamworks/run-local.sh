#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
config="${1:-Debug}"
case "$config" in
  Debug|Release) ;;
  Release-Steam)
    if [[ ! -f Steamworks/sdk/redistributable_bin/osx/libsteam_api.dylib ]]; then
      echo '请先配置 macOS/Steamworks/sdk，详见开发指南/本地运行指南.md。' >&2
      exit 1
    fi ;;
  *) echo "Usage: $0 [Debug|Release|Release-Steam]" >&2; exit 2 ;;
esac
out="$PWD/.build/LocalDerivedData"
xcodebuild -project MousePointer.xcodeproj -scheme MousePointer -configuration "$config" \
  -destination 'platform=macOS' -derivedDataPath "$out" CODE_SIGN_IDENTITY=- \
  CODE_SIGN_STYLE=Manual OTHER_CODE_SIGN_FLAGS= DEVELOPMENT_TEAM= build
bin="$out/Build/Products/$config/MousePointer.app/Contents/MacOS/MousePointer"
if [[ "$config" == Release-Steam ]]; then
  mkdir -p "$out/SteamLocal"
  cd "$out/SteamLocal"
  export MOUSEPOINTER_LOCAL_STEAM=1
  printf '%s\n' 4855690 > steam_appid.txt
fi
exec "$bin"
