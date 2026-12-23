#!/bin/bash
# Builds dist/Footprint.app.
#
# SIGN_IDENTITY  name of a signing certificate. Without it the signature is ad hoc.
set -euo pipefail

cd "$(dirname "$0")/.."

app=dist/Footprint.app
work=""
trap 'if [ -n "$work" ]; then rm -rf "$work"; fi' EXIT

die() {
    echo "error: $*" >&2
    exit 1
}

# Prints the folder that holds the products of a release build with the given options.
bin_path() {
    swift build -c release "$@" --show-bin-path
}

# Sets `binary` and `bin_dir`. A universal binary needs xcbuild (full Xcode) or two separate builds.
build_binary() {
    if xcodebuild -version >/dev/null 2>&1; then
        swift build -c release --arch arm64 --arch x86_64
        bin_dir=$(bin_path --arch arm64 --arch x86_64)
        binary=$bin_dir/Footprint
        return
    fi

    local host other
    host=$(uname -m)
    if [ "$host" = arm64 ]; then other=x86_64; else other=arm64; fi

    swift build -c release --triple "$host-apple-macosx14.0"
    bin_dir=$(bin_path --triple "$host-apple-macosx14.0")
    binary=$bin_dir/Footprint

    if swift build -c release --triple "$other-apple-macosx14.0"; then
        lipo -create "$binary" "$(bin_path --triple "$other-apple-macosx14.0")/Footprint" \
            -output "$work/Footprint"
        binary=$work/Footprint
    else
        echo "warning: cannot build for $other. The app runs only on $host Macs." >&2
        echo "warning: install Xcode to build a universal app." >&2
    fi
}

make_icon() {
    local iconset=$work/AppIcon.iconset size
    mkdir "$iconset"
    for size in 16 32 128 256 512; do
        sips -z "$size" "$size" Packaging/AppIcon.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
        sips -z $((size * 2)) $((size * 2)) Packaging/AppIcon.png \
            --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
    done
    iconutil -c icns "$iconset" -o "$app/Contents/Resources/AppIcon.icns"
}

assemble() {
    local version build bundle
    version=$(tr -d '[:space:]' <VERSION)
    build=$(git rev-list --count HEAD 2>/dev/null || echo 1)

    rm -rf "$app"
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
    sed -e "s/__VERSION__/$version/" -e "s/__BUILD__/$build/" Packaging/Info.plist \
        >"$app/Contents/Info.plist"
    plutil -lint "$app/Contents/Info.plist" >/dev/null
    printf 'APPL????' >"$app/Contents/PkgInfo"

    cp "$binary" "$app/Contents/MacOS/Footprint"
    strip -S -x "$app/Contents/MacOS/Footprint"
    make_icon

    # SwiftPM puts the resources of a target in a bundle next to the binary.
    for bundle in "$bin_dir"/*.bundle; do
        if [ -d "$bundle" ]; then
            cp -R "$bundle" "$app/Contents/Resources/"
        fi
    done
}

# The app is not sandboxed: a sandboxed app cannot look at the disk.
sign() {
    local identity=${SIGN_IDENTITY:--}
    # Notarization needs a secure timestamp. An ad hoc signature cannot have one.
    local timestamp=--timestamp
    if [ "$identity" = - ]; then timestamp=--timestamp=none; fi

    codesign --force --options runtime "$timestamp" --sign "$identity" "$app"
    codesign --verify --strict --verbose=2 "$app"
}

[ "$(uname -s)" = Darwin ] || die "the app can only be built on macOS"
command -v swift >/dev/null || die "Swift is missing. Run: xcode-select --install"

work=$(mktemp -d)
binary=""
bin_dir=""

build_binary
assemble
sign
echo "Built $app ($(lipo -archs "$app/Contents/MacOS/Footprint"))"
