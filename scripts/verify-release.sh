#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "Usage: $0 <unsigned UPCPocket.app>" >&2
  exit 2
fi

app=$1
binary="$app/UPCPocket"
xcrun lipo "$binary" -verify_arch arm64
test ! -e "$app/embedded.mobileprovision"
test ! -e "$app/_CodeSignature"
test -z "$(find "$app" -iname '*kotlin*' -o -iname '*upcpocketkit*')"

python3 - "$app/Info.plist" <<'PY'
import plistlib
import sys

with open(sys.argv[1], "rb") as plist:
    info = plistlib.load(plist)
assert info["CFBundleIdentifier"] == "com.upcpocket.ios"
assert info["MinimumOSVersion"] == "17.0"
assert sorted(info["UIDeviceFamily"]) == [1, 2]
assert info["NSAppTransportSecurity"] == {
    "NSExceptionDomains": {"dfcz.upc.edu.cn": {"NSExceptionAllowsInsecureHTTPLoads": True}}
}
assert info.get("NSLocationWhenInUseUsageDescription")
assert "NSLocationAlwaysAndWhenInUseUsageDescription" not in info
PY

if xcrun otool -L "$binary" | grep -Ei 'upcpocketkit|kotlin|konan'; then
  echo "Unexpected dynamic dependency" >&2
  exit 1
fi
if xcrun nm -a "$binary" | grep -Ei 'kfun:|kotlin_|konan_|UPCPocketKit'; then
  echo "Unexpected bundled native symbols" >&2
  exit 1
fi

resources="$(cd "$(dirname "$0")/../iosApp/Sources/CampusMapResources" && pwd)"
for name in campus_map.json CampusMap-Provenance.txt CampusMap-ODbL.txt CampusMap-MIT.txt; do
  cmp "$resources/$name" "$app/CampusMapResources/$name"
done
echo "Unsigned arm64 Release verified for iPhone and iPad (iOS 17.0+)"
