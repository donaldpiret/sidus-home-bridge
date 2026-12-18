#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
swift test -c release --disable-automatic-resolution -Xcc "-ffile-prefix-map=$PWD=." "$@"
mkdir -p build
stage=$(mktemp -d "$PWD/build/stage.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/SidusHomeBridge.app"
bin=$app/Contents/MacOS
res=$app/Contents/Resources
mkdir -p "$bin" "$res"
cp Mac/Info.plist "$app/Contents/"
cp Mac/AppIcon.icns "$res/"
cp .build/release/SidusHomeBridge "$bin/"
strip -S -x "$bin/SidusHomeBridge"
for bundle in .build/release/*.bundle(N); do ditto "$bundle" "$res/${bundle:t}"; done
for dylib in $(otool -L "$bin/SidusHomeBridge" | awk '/@rpath\/libswift/{sub(/@rpath\//,"",$1);print $1}'); do
    lib=$(find "$(xcode-select -p)/Toolchains" -path "*/macosx/$dylib" -print -quit)
    test -n "$lib"
    cp "$lib" "$bin/"
done
for rpath in $(otool -l "$bin/SidusHomeBridge" | awk '/cmd LC_RPATH/{getline;getline;if($2 ~ /^\/Applications/) print $2}'); do
    install_name_tool -delete_rpath "$rpath" "$bin/SidusHomeBridge"
done
cp LICENSE "$res/Notices.txt"
for license in .build/checkouts/*/LICENSE*(N) .build/checkouts/HAP/Sources/*/LICENSE*(N); do
    if [[ -f "$license" ]]; then
        echo "\n\n${license:h:t}" >> "$res/Notices.txt"
        cat "$license" >> "$res/Notices.txt"
    fi
done
codesign --force --deep --sign - "$app"
codesign --verify --deep --strict "$app"
"$bin/SidusHomeBridge" --self-test
ditto -c -k --keepParent "$app" "$stage/SidusHomeBridge.zip"
rm -rf build/SidusHomeBridge.app
mv "$app" "$stage/SidusHomeBridge.zip" build/
echo "Ready in build/SidusHomeBridge.app and build/SidusHomeBridge.zip"
