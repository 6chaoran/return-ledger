#!/bin/bash
set -euo pipefail

project_dir=$(cd "$(dirname "$0")/.." && pwd)
output=${1:-"$project_dir/ReturnLedger.ipa"}
if [[ "$output" != /* ]]; then
    output="$PWD/$output"
fi
if [[ "$output" != *.ipa ]]; then
    echo "Use an output filename ending in .ipa." >&2
    exit 1
fi

sdk=${IOS_SDK_PATH:-}
if [[ -z "$sdk" ]] && ! sdk=$(xcrun --sdk iphoneos --show-sdk-path); then
    echo "Select Xcode or set IOS_SDK_PATH to an iPhoneOS SDK." >&2
    exit 1
fi
swiftc=$(xcrun --find swiftc)
clang=$(xcrun --find clang)
plist=/usr/libexec/PlistBuddy
sdk_version=$("$plist" -c 'Print :Version' "$sdk/SDKSettings.plist")
sdk_build=$("$plist" -c 'Print :ProductBuildVersion' "$sdk/System/Library/CoreServices/SystemVersion.plist")
minimum_os=$("$plist" -c 'Print :MinimumOSVersion' "$project_dir/Resources/Info.plist")
target="arm64-apple-ios$minimum_os"

stage=$(mktemp -d "${TMPDIR:-/tmp}/return-ledger.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/Payload/ReturnLedger.app"
mkdir -p "$app"

"$swiftc" -sdk "$sdk" -target "$target" -swift-version 5 -O -whole-module-optimization \
    -parse-as-library -module-name ReturnLedger -module-cache-path "$stage/ModuleCache" \
    -runtime-compatibility-version none \
    -c "$project_dir"/Sources/*.swift -o "$stage/ReturnLedger.o"
"$clang" -target "$target" -isysroot "$sdk" -L"$sdk/usr/lib/swift" \
    -Wl,-rpath,/usr/lib/swift -Wl,-dead_strip "$stage/ReturnLedger.o" -o "$app/ReturnLedger"

cp "$project_dir"/Resources/*.png "$app/"
cp "$project_dir/Resources/Info.plist" "$app/Info.plist"
"$plist" -c 'Add :DTPlatformName string iphoneos' "$app/Info.plist"
"$plist" -c "Add :DTPlatformVersion string $sdk_version" "$app/Info.plist"
"$plist" -c "Add :DTSDKName string iphoneos$sdk_version" "$app/Info.plist"
"$plist" -c "Add :DTSDKBuild string $sdk_build" "$app/Info.plist"
plutil -convert binary1 "$app/Info.plist"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict "$app"

(
    cd "$stage"
    COPYFILE_DISABLE=1 zip -q -X -r "$stage/ReturnLedger.ipa" Payload
)
unzip -tq "$stage/ReturnLedger.ipa"
mv -f "$stage/ReturnLedger.ipa" "$output"
printf '%s\n' "$output"
