#!/bin/bash
# 在 macOS 上使用本机 SDK 生成通用应用。每次构建都在独立目录中进行，
# 即使中途失败也不会覆盖已有的可运行版本。
set -euo pipefail
cd "$(dirname "$0")/.."
# 日常源码安装可固定开发签名。正式签名、上传 Apple 公证只在人工明确选择后执行。
mode="${1:-local}"
case "$mode" in
    local|--with-updates|--release) ;;
    *) echo "用法：bash Scripts/package.sh [--with-updates | --release]" >&2; exit 2 ;;
esac
identity="$(python3 Scripts/signing.py --identity)"
if [[ "$mode" != local && "$identity" == "-" ]]; then
    echo "启用应用内更新需要固定的代码签名身份。" >&2
    exit 1
fi
if [[ "$mode" == --release ]]; then
    : "${TWINLY_NOTARY_PROFILE:?请指定已保存的 notarytool 钥匙串配置名称}"
    if [[ -n "$(git status --porcelain)" ]]; then
        echo "正式构建需要干净的提交，保留改动并停止。" >&2
        exit 1
    fi
    sourceRevision="$(git rev-parse --verify HEAD)"
fi
version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)"
image="Twinly-$version-universal.dmg"
mkdir -p dist
for target in "dist/$image" "dist/$image.sha256"; do
    if [[ -e "$target" || -L "$target" ]]; then
        echo "目标已存在，保留原文件并停止：$target" >&2
        exit 1
    fi
done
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
if [[ "$mode" == --release ]]; then
    # 记录构建所用的提交，发布前复核标签和清单，避免将旧安装包误发到新版本。
    plutil -insert TwinlySourceRevision -string "$sourceRevision" "$app/Contents/Info.plist"
fi
# 系统在 .lproj 目录中寻找授权说明和服务名称。菜单、窗口等应用内文案由 Twinly 自行加载。
# 资源缺失时由脚本的 set -e 终止，避免分发只带部分语言的应用。
cp Sources/Twinly/Localization/Messages.json "$app/Contents/Resources/"
cp -R Sources/Twinly/Localization/*.lproj "$app/Contents/Resources/"
# 版本和校验值唯一来源为 Package.swift。解压前核对摘要，框架只写入当前构建目录。
flags=(-parse-as-library -module-name Twinly)
if [[ "$mode" != local ]]; then
    python3 -B Scripts/sparkle_tools.py "$build/Sparkle"
    frameworks="$app/Contents/Frameworks"
    mkdir "$frameworks"
    framework="$frameworks/Sparkle.framework"
    ditto "$build/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" "$framework"
    cp "$build/Sparkle/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE.txt"
    # -p 只查询公开密钥。尚未生成或钥匙串不可用时停止，不为新版本自动换密钥。
    account="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' Resources/Info.plist)"
    publicKey="$("$build/Sparkle/bin/generate_keys" --account "$account" -p)"
    [[ "$publicKey" =~ ^[A-Za-z0-9+/]{43}=$ ]]
    plutil -insert SUPublicEDKey -string "$publicKey" "$app/Contents/Info.plist"
    flags+=(-F "$frameworks" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks)
fi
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
        -whole-module-optimization "${flags[@]}" \
        Sources/Twinly/*.swift -o "$build/$arch"
done
bin="$app/Contents/MacOS/Twinly"
lipo -create "$build/arm64" "$build/x86_64" -output "$bin"
# -verify_arch 之后所有参数都会被当作架构名，输入文件需放在该选项之前。
lipo "$bin" -verify_arch arm64 x86_64
lipo "$bin" -info
# 逐层签名。Downloader 自带的沙盒权限只属于该服务，不能复制给文件管理器主进程。
sign=(--force --sign "$identity")
if [[ "$mode" == --release ]]; then
    sign+=(--options runtime --timestamp)
else
    sign+=(--timestamp=none)
fi
if [[ "$mode" != local ]]; then
    embedded="$framework/Versions/B"
    codesign "${sign[@]}" "$embedded/XPCServices/Installer.xpc"
    codesign "${sign[@]}" --preserve-metadata=entitlements "$embedded/XPCServices/Downloader.xpc"
    codesign "${sign[@]}" "$embedded/Autoupdate"
    codesign "${sign[@]}" "$embedded/Updater.app"
    codesign "${sign[@]}" "$framework"
    otool -L "$bin" | grep -F '@rpath/Sparkle.framework/' >/dev/null
fi
codesign "${sign[@]}" "$app"
codesign --verify --deep --strict --all-architectures "$app"
# 只核对新旧签名，保留旧应用、隐私授权和用户偏好。
verify=("$app")
if [[ -n "${TWINLY_PREVIOUS_APP:-}" ]]; then verify+=(--previous "$TWINLY_PREVIOUS_APP"); fi
if [[ "$mode" == --release ]]; then verify+=(--distribution); fi
python3 Scripts/signing.py "${verify[@]}"

stage="$build/镜像"
mkdir "$stage"
mv "$app" "$stage/"
ln -s /Applications "$stage/Applications"
hdiutil create -quiet -fs HFS+ -format UDZO -volname "Twinly" -srcfolder "$stage" "$build/$image"
if [[ "$mode" == --release ]]; then
    # 先公证再计算校验值与 Sparkle 签名。票据装订会改变 DMG 字节。
    [[ "$(git rev-parse --verify HEAD)" == "$sourceRevision" && -z "$(git status --porcelain)" ]]
    codesign --sign "$identity" --timestamp "$build/$image"
    xcrun notarytool submit "$build/$image" --keychain-profile "$TWINLY_NOTARY_PROFILE" --wait
    xcrun stapler staple "$build/$image"
    xcrun stapler validate "$build/$image"
    codesign --verify --strict "$build/$image"
fi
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
# 构建目录与 dist 在同一个项目内。通过独占创建硬链接交付，避免并发覆盖。
# 不跨卷复制，不跟随已存在的同名目录。出错时只保留已成功写入的文件。
python3 -c 'import os, sys; os.link(sys.argv[1], sys.argv[2])' "$build/$image" "dist/$image"
# 在子进程里切换目录，保留主进程的项目根路径，用于退出时校验清理边界。
(
    cd dist
    set -C
    shasum -a 256 "$image" > "$image.sha256"
    cat "$image.sha256"
)
