#!/bin/bash
# 在 macOS 上使用本机 SDK 生成通用应用。每次构建都在独立目录中进行，
# 即使中途失败也不会覆盖已有的可运行版本。
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p dist
build="$(mktemp -d "$PWD/.build-twinly.XXXXXX")"
cleanup() { if [[ "$build" == "$PWD"/.build-twinly.?????? ]]; then rm -rf -- "$build"; fi; }
trap cleanup EXIT
app="$build/Twinly.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$build/Twinly.iconset"
cp Resources/Info.plist "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist"

# 保留标准和 Retina 两套图标，Finder 与 Dock 均可按尺寸选取。
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" Resources/Twinly.png --out "$build/Twinly.iconset/icon_${size}x${size}.png" >/dev/null
    sips -z "$((size*2))" "$((size*2))" Resources/Twinly.png --out "$build/Twinly.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$build/Twinly.iconset" -o "$app/Contents/Resources/Twinly.icns"
sdk="$(xcrun --sdk macosx --show-sdk-path)"
for arch in arm64 x86_64; do
    xcrun swiftc -sdk "$sdk" -target "$arch-apple-macosx13.0" -swift-version 5 -Osize \
        -whole-module-optimization -parse-as-library -module-name Twinly \
        Sources/Twinly/*.swift -o "$build/$arch"
done
bin="$app/Contents/MacOS/Twinly"
lipo -create "$build/arm64" "$build/x86_64" -output "$bin"
lipo -verify_arch arm64 x86_64 "$bin"
lipo -info "$bin"
# 仅用本机临时签名校验应用完整性，不读证书、账号或公证凭据。
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict --verbose=2 "$app"

version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)"
stage="$build/镜像"
mkdir "$stage"
mv "$app" "$stage/"
ln -s /Applications "$stage/Applications"
image="Twinly-$version-universal.dmg"
hdiutil create -quiet -format UDZO -volname "Twinly" -srcfolder "$stage" "$build/$image"
hdiutil verify "$build/$image" >/dev/null
mv -f "$build/$image" "dist/$image"
cd dist
shasum -a 256 "$image" > "$image.sha256"
cat "$image.sha256"
