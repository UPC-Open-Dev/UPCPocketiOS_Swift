#!/usr/bin/env bash
set -euo pipefail

usage() {
  echo "Usage: $0 <disposable iOS simulator UUID> <new output directory> [native ref]"
  echo "Optional KMP_SIM_FRAMEWORK points to an already compiled arm64 simulator framework."
}
if [[ $# -lt 2 || $# -gt 3 ]]; then usage >&2; exit 2; fi

root=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
simulator=$1
native_ref=${3:-HEAD}
baseline_ref=e831a3433f871b2b15eeeed3dcc82369d35e5b32
mkdir "$2"
output=$(cd "$2" && pwd)
export DEVELOPER_DIR=${DEVELOPER_DIR:-$(xcode-select -p)}

{
  sw_vers
  xcodebuild -version
  sysctl -n machdep.cpu.brand_string hw.memsize
  printf 'Simulator: %s\n' "$simulator"
  git -C "$root" rev-parse "$baseline_ref" "$native_ref"
} > "$output/environment.txt"

for variant in baseline native; do
  ref=$native_ref
  if [[ "$variant" == baseline ]]; then ref=$baseline_ref; fi
  source_dir="$output/$variant/source"
  mkdir -p "$source_dir"
  git -C "$root" archive "$ref" | tar -x -C "$source_dir"
  cp "$root/scripts/benchmarks/ArchitectureBenchmarks.swift" "$source_dir/iosApp/Tests/"
  cp "$root/scripts/benchmarks/campus-cache-v1.json" "$source_dir/iosApp/Tests/Fixtures/"
done

baseline="$output/baseline/source"
if [[ -n "${KMP_SIM_FRAMEWORK:-}" ]]; then
  framework=$KMP_SIM_FRAMEWORK
  printf 'Supplied simulator slice: %s\n' "$framework" > "$output/kmp-framework.log"
else
  (
    cd "$baseline"
    /usr/bin/time -p ./gradlew :shared:linkReleaseFrameworkIosSimulatorArm64
  ) > "$output/kmp-framework.log" 2>&1
  framework="$baseline/shared/build/bin/iosSimulatorArm64/releaseFramework/UPCPocketKit.framework"
fi
mkdir -p "$baseline/iosApp/Frameworks"
xcodebuild -create-xcframework -framework "$framework"   -output "$baseline/iosApp/Frameworks/UPCPocketKit.xcframework" > "$output/xcframework.log" 2>&1

xcrun simctl bootstatus "$simulator" -b > "$output/simulator.log" 2>&1
if xcrun simctl get_app_container "$simulator" com.upcpocket.ios app > /dev/null 2>&1; then
  echo "Use a disposable simulator without UPCPocket installed." >&2
  exit 2
fi
for variant in baseline native; do
  directory="$output/$variant"
  source_dir="$directory/source"
  # The native script verifies the pinned generator. The baseline has already received its own slice.
  if [[ "$variant" == baseline ]]; then
    sed '/^mkdir -p iosApp\/Frameworks$/d; /^ditto shared\/build\/XCFrameworks/d'       "$source_dir/iosApp/generate-project.sh" > "$source_dir/iosApp/generate-benchmark-project.sh"
    bash "$source_dir/iosApp/generate-benchmark-project.sh" > "$directory/generate.log" 2>&1
  else
    "$source_dir/iosApp/generate-project.sh" > "$directory/generate.log" 2>&1
  fi
done

xcrun clang -Wall -Wextra -Werror "$root/scripts/benchmarks/footprint.c" -o "$output/footprint"
destination="platform=iOS Simulator,id=$simulator"
mode=(-configuration Release -destination "$destination" -jobs 6 ENABLE_TESTABILITY=YES
      SWIFT_ACTIVE_COMPILATION_CONDITIONS=OFFLINE_UI_TESTING COMPILER_INDEX_STORE_ENABLE=NO)
for variant in baseline native; do
  directory="$output/$variant"
  (
    /usr/bin/time -p xcodebuild build-for-testing -project "$directory/source/iosApp/UPCPocket.xcodeproj"       -scheme UPCPocket -derivedDataPath "$directory/derived" "${mode[@]}"
  ) > "$directory/clean-build.log" 2>&1
done

# Interleave no-change incremental builds to reduce the effect of host drift.
for iteration in 1 2 3; do
  for variant in baseline native; do
    directory="$output/$variant"
    (
      /usr/bin/time -p xcodebuild build-for-testing -project "$directory/source/iosApp/UPCPocket.xcodeproj"         -scheme UPCPocket -derivedDataPath "$directory/derived" "${mode[@]}"
    ) > "$directory/incremental-$iteration.log" 2>&1
  done
done

for variant in baseline native; do
  directory="$output/$variant"
  # Use an otherwise idle, dedicated simulator. Remove the previous app before switching variants.
  if [[ "$variant" == native ]]; then xcrun simctl uninstall "$simulator" com.upcpocket.ios; fi
  xcodebuild test-without-building -project "$directory/source/iosApp/UPCPocket.xcodeproj"     -scheme UPCPocket -configuration Release -destination "$destination" -derivedDataPath "$directory/derived"     -parallel-testing-enabled NO -only-testing:UPCPocketTests/ArchitectureBenchmarks     -only-testing:UPCPocketUITests/OfflineFlowTests/testReleaseLaunchMetric     -resultBundlePath "$directory/benchmark.xcresult" > "$directory/workloads.log" 2>&1
  xcrun xcresulttool get test-results metrics --path "$directory/benchmark.xcresult" > "$directory/metrics.json"

  xcrun simctl install "$simulator" "$directory/derived/Build/Products/Release-iphonesimulator/UPCPocket.app"
  for iteration in 1 2 3 4 5; do
    launch=$(SIMCTL_CHILD_UPCPOCKET_UI_TEST_STORE="benchmark-footprint-$iteration" \
      xcrun simctl launch --terminate-running-process "$simulator" com.upcpocket.ios)
    pid=${launch##* }
    sleep 5
    if ! "$output/footprint" "$pid" >> "$directory/footprint.samples" 2>> "$directory/footprint.errors"; then
      echo "Footprint unavailable for simulator sample $iteration" >&2
    fi
  done
  xcrun simctl terminate "$simulator" com.upcpocket.ios
done
python3 "$root/scripts/benchmarks/summarize.py" "$output"
