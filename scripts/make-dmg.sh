#!/bin/bash
# Fabrique Cairn.app (version optimisée « Release ») et un fichier .dmg prêt à installer.
#
#   ./scripts/make-dmg.sh                 signé avec ton équipe Xcode (sinon, signature locale)
#   ./scripts/make-dmg.sh --adhoc         signature locale, sans compte Apple (CI, autre Mac)
#   ./scripts/make-dmg.sh --developer-id  pour une diffusion publique : signature « Developer ID »
#                                         (compte Apple Developer payant), puis notarisation si
#                                         NOTARY_PROFILE est défini (voir README, « Distribuer »)
#
# Résultat : dist/Cairn-<version>.dmg (ouvrir, glisser Cairn dans Applications).
set -euo pipefail
cd "$(dirname "$0")/.."

MODE=auto
for arg in "$@"; do
    case "$arg" in
        --adhoc) MODE=adhoc ;;
        --developer-id) MODE=developer-id ;;
        -h|--help) sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "Option inconnue : $arg (voir --help)" >&2; exit 2 ;;
    esac
done

BUILD="$PWD/build/release"
LOG="$BUILD/xcodebuild.log"
APP="$BUILD/Release/Cairn.app"

build() {
    rm -rf "$BUILD"
    mkdir -p "$BUILD"
    if ! xcodebuild -project SecuWiki.xcodeproj -target SecuWiki -configuration Release \
            SYMROOT="$BUILD" "$@" build >"$LOG" 2>&1; then
        return 1
    fi
    test -d "$APP"
}

echo "▸ Compilation de Cairn (Release)…"
case "$MODE" in
    auto)
        if ! build; then
            echo "  Signature avec ton équipe Xcode impossible : signature locale à la place."
            build CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= || {
                tail -n 40 "$LOG"; echo "✗ Échec de la compilation (journal complet : $LOG)" >&2; exit 1; }
        fi
        ;;
    adhoc)
        build CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= || {
            tail -n 40 "$LOG"; echo "✗ Échec de la compilation (journal complet : $LOG)" >&2; exit 1; }
        ;;
    developer-id)
        build CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="Developer ID Application" OTHER_CODE_SIGN_FLAGS=--timestamp || {
            tail -n 40 "$LOG"; echo "✗ Échec : il faut un certificat « Developer ID Application » dans le Trousseau." >&2; exit 1; }
        ;;
esac

codesign --verify --deep --strict "$APP"
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
SIGNER=$(codesign -dv "$APP" 2>&1 | sed -n 's/^Authority=//p' | head -n 1)
echo "  Cairn $VERSION, signé par : ${SIGNER:-signature locale (ad hoc)}"

echo "▸ Création du .dmg…"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications" # à l'ouverture : glisser Cairn sur Applications
mkdir -p dist
DMG="dist/Cairn-$VERSION.dmg"
rm -f "$DMG"
# hdiutil échoue parfois avec « Ressource occupée » juste après une copie : on réessaie.
for attempt in 1 2 3; do
    if hdiutil create -volname "Cairn" -srcfolder "$STAGE" -ov -format UDZO -fs HFS+ "$DMG" >/dev/null; then
        break
    fi
    [ "$attempt" = 3 ] && { echo "✗ hdiutil n'a pas pu créer le .dmg" >&2; exit 1; }
    sleep 3
done

if [ "$MODE" = developer-id ]; then
    codesign --sign "Developer ID Application" --timestamp "$DMG"
    if [ -n "${NOTARY_PROFILE:-}" ]; then
        echo "▸ Notarisation par Apple (quelques minutes)…"
        xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
        xcrun stapler staple "$DMG"
    else
        echo "  NOTARY_PROFILE non défini : .dmg signé mais pas notarisé."
    fi
fi

echo "✓ $DMG ($(du -h "$DMG" | cut -f1))"
echo "  SHA-256 : $(shasum -a 256 "$DMG" | cut -d' ' -f1)"
