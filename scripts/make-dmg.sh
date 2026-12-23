#!/bin/bash
# Builds the app and puts it in dist/Footprint-<version>.dmg.
#
# SIGN_IDENTITY   name of a signing certificate, see build-app.sh.
# NOTARY_PROFILE  keychain profile for notarytool. Needs a Developer ID in SIGN_IDENTITY.
#                 Create it with: xcrun notarytool store-credentials
set -euo pipefail

cd "$(dirname "$0")/.."

# The last versions that run on the Python of the Command Line Tools (3.9).
dmgbuild_packages=(dmgbuild==1.6.5 ds_store==1.3.1 mac_alias==2.2.2)

work=""
trap 'if [ -n "$work" ]; then rm -rf "$work"; fi' EXIT

die() {
    echo "error: $*" >&2
    exit 1
}

# Fails when Python or the network is missing.
install_dmgbuild() {
    command -v python3 >/dev/null &&
        python3 -m venv "$work/venv" &&
        "$work/venv/bin/pip" install --quiet --disable-pip-version-check "${dmgbuild_packages[@]}"
}

# A window with a background picture. dmgbuild does not need Finder, so this also works in CI.
styled_dmg() {
    "$work/venv/bin/dmgbuild" --settings Packaging/dmg-settings.py \
        -D app="$PWD/dist/Footprint.app" \
        -D background="$PWD/Packaging/dmg-background.png" \
        Footprint "$dmg"
}

plain_dmg() {
    mkdir "$work/root"
    ditto dist/Footprint.app "$work/root/Footprint.app"
    ln -s /Applications "$work/root/Applications"
    hdiutil create -volname Footprint -srcfolder "$work/root" -fs HFS+ -format UDZO -ov "$dmg"
}

notarize() {
    [ -n "${SIGN_IDENTITY:-}" ] || die "NOTARY_PROFILE needs SIGN_IDENTITY"
    xcrun notarytool submit "$dmg" --keychain-profile "$NOTARY_PROFILE" --wait
    # Fails when Apple rejected the file, so a bad result does not pass.
    xcrun stapler staple "$dmg"
}

if [ -n "${NOTARY_PROFILE:-}" ] && [ -z "${SIGN_IDENTITY:-}" ]; then
    die "NOTARY_PROFILE needs SIGN_IDENTITY"
fi

scripts/build-app.sh

dmg=dist/Footprint-$(tr -d '[:space:]' <VERSION).dmg
rm -f "$dmg"
work=$(mktemp -d)

if install_dmgbuild; then
    styled_dmg
else
    echo "warning: cannot install dmgbuild. Making a plain disk image." >&2
    plain_dmg
fi

if [ -n "${SIGN_IDENTITY:-}" ]; then
    codesign --force --timestamp --sign "$SIGN_IDENTITY" "$dmg"
fi
if [ -n "${NOTARY_PROFILE:-}" ]; then
    notarize
fi

echo "Disk image: $dmg"
shasum -a 256 "$dmg"
