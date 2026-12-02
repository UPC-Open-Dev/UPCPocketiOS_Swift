#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

version=2.49.0
if [[ "$(xcodegen --version 2>/dev/null || true)" == "Version: $version" ]]; then
  generator=xcodegen
else
  tool_dir=$(mktemp -d)
  trap 'rm -rf "$tool_dir"' EXIT
  archive="$tool_dir/xcodegen.zip"
  curl --fail --silent --show-error --location --retry 3 \
    "https://github.com/yonaskolb/XcodeGen/releases/download/$version/xcodegen.zip" -o "$archive"
  printf '%s  %s\n' ae5598b33a19ad1e23e775d6648f97375c3529c970905f489358a21055b65e53 "$archive" |
    shasum -a 256 -c
  unzip -q "$archive" -d "$tool_dir"
  generator="$tool_dir/xcodegen/bin/xcodegen"
fi

"$generator" generate --spec iosApp/project.yml
