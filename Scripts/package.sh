#!/bin/bash
# 在 macOS 上使用本机 SDK 生成通用应用。每次构建都在独立目录中进行，
# 即使中途失败也不会覆盖已有的可运行版本。
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p dist
build="$(mktemp -d "$PWD/.build-twinly.XXXXXX")"
mount="$build/只读复核"
mounted=0
cleanup() {
    # 只清理本次创建的目录。若卸载遇到占用，保留临时目录，避免跨挂载点清理。
    if [[ "$mounted" == 1 ]]; then hdiutil detach -quiet "$mount" || return 1; fi
    if [[ "$build" == "$PWD"/.build-twinly.?????? ]]; then rm -rf -- "$build"; fi
}
trap cleanup EXIT
app="$build/Twinly.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$build/Twinly.iconset"
cp Resources/Info.plist "$app/Contents/Info.plist"
# 系统在 .lproj 目录中寻找授权说明和服务名称。菜单、窗口等应用内文案由 Twinly 自行加载。
# 资源缺失时由脚本的 set -e 终止，避免分发只带部分语言的应用。
cp Sources/Twinly/Localization/Messages.json "$app/Contents/Resources/"
cp -R Sources/Twinly/Localization/*.lproj "$app/Contents/Resources/"
plutil -lint "$app/Contents/Info.plist"

# 保留标准和 Retina 两套图标，Finder 与 Dock 均可按尺寸选取。
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" Sources/Twinly/Twinly.png --out "$build/Twinly.iconset/icon_${size}x${size}.png" >/dev/null
    sips -z "$((size*2))" "$((size*2))" Sources/Twinly/Twinly.png --out "$build/Twinly.iconset/icon_${size}x${size}@2x.png" >/dev/null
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
# -verify_arch 之后所有参数都会被当作架构名，输入文件需放在该选项之前。
lipo "$bin" -verify_arch arm64 x86_64
lipo "$bin" -info
# 仅用本机临时签名校验应用完整性，不读证书、账号或公证凭据。
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict --all-architectures --verbose=2 "$app"

version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)"
stage="$build/镜像"
mkdir "$stage"
mv "$app" "$stage/"
ln -s /Applications "$stage/Applications"
image="Twinly-$version-universal.dmg"
hdiutil create -quiet -fs HFS+ -format UDZO -volname "Twinly" -srcfolder "$stage" "$build/$image"
hdiutil verify "$build/$image" >/dev/null

# 从最终镜像中核对用户将拖入“应用程序”的那份应用，避免只验证临时构建目录。
mkdir "$mount"
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$mount" "$build/$image"
mounted=1
test "$(readlink "$mount/Applications")" = /Applications
test -x "$mount/Twinly.app/Contents/MacOS/Twinly"
test -s "$mount/Twinly.app/Contents/Resources/Twinly.icns"
cmp "$stage/Twinly.app/Contents/MacOS/Twinly" "$mount/Twinly.app/Contents/MacOS/Twinly"
codesign --verify --strict --all-architectures --verbose=2 "$mount/Twinly.app"
hdiutil detach -quiet "$mount"
mounted=0
mv -f "$build/$image" "dist/$image"
# 在子进程里切换目录，保留主进程的项目根路径，用于退出时校验清理边界。
(
    cd dist
    shasum -a 256 "$image" > "$image.sha256"
    cat "$image.sha256"
)
