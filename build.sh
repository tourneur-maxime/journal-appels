#!/bin/bash
# Reconstruit l'application (et, avec « test », lance les tests automatisés).
# Usage : ./build.sh          -> build/JournalAppels.app
#         ./build.sh test     -> application + tests sur des .xlsx synthétiques
# Prérequis : les seuls Command Line Tools (swiftc, codesign, plutil, zip, unzip).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD="$ROOT/build"
APP="$BUILD/JournalAppels.app"
TARGET="arm64-apple-macos13.0"
SWIFTFLAGS=(-O -swift-version 5 -target "$TARGET")

ZIP="$BUILD/JournalAppels.zip"
CHECK=""
ZIP_VERIFIED=0
# Quoi qu'il arrive (échec, interruption), le dossier de vérification est supprimé,
# et l'archive aussi tant qu'elle n'est pas marquée vérifiée.
cleanup() {
    if [ -n "$CHECK" ]; then rm -rf "$CHECK"; fi
    if [ "$ZIP_VERIFIED" != 1 ] && [ -e "$ZIP" ]; then
        rm -f "$ZIP"
        echo "Archive non vérifiée supprimée : $ZIP" >&2
    fi
    return 0
}
trap cleanup EXIT
trap 'echo "Construction interrompue." >&2; exit 130' INT TERM HUP

mkdir -p "$BUILD"
# L'ancienne archive ne doit pas survivre à une construction ou à des tests en échec.
rm -f "$ZIP"

echo "==> Compilation de l'application"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/fr.lproj"
swiftc "${SWIFTFLAGS[@]}" \
    "$ROOT"/Sources/Core/*.swift "$ROOT"/Sources/Logo/*.swift "$ROOT"/Sources/App/*.swift \
    -o "$APP/Contents/MacOS/JournalAppels"

echo "==> Icône (dessinée par code : Sources/Logo/Logo.swift)"
swiftc "${SWIFTFLAGS[@]}" "$ROOT"/Sources/Logo/*.swift "$ROOT"/Tools/make-icon/main.swift -o "$BUILD/make-icon"
rm -rf "$BUILD/AppIcon.iconset"
"$BUILD/make-icon" "$BUILD/AppIcon.iconset"
iconutil -c icns "$BUILD/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
cp "$BUILD/AppIcon.iconset/icon_512x512.png" "$BUILD/AppIcon-512.png"

plutil -lint "$ROOT/Resources/Info.plist" >/dev/null
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "==> Signature ad hoc"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
echo "Application prête : $APP"

if [[ "${1:-}" == "test" ]]; then
    echo "==> Compilation des tests"
    swiftc "${SWIFTFLAGS[@]}" \
        "$ROOT"/Sources/Core/*.swift "$ROOT"/Tests/*.swift \
        -o "$BUILD/tests-runner"
    echo "==> Génération des fichiers synthétiques"
    rm -rf "$BUILD/fixtures"
    "$ROOT/Tests/make-fixtures.sh" "$BUILD/fixtures"
    echo "==> Lancement des tests"
    "$BUILD/tests-runner" "$BUILD/fixtures" "$APP/Contents/MacOS/JournalAppels"
fi

# Archive à envoyer : créée seulement après une construction réussie (et des tests verts avec « test »).
# --norsrc --noextattr : pas d'entrées « ._* » (attributs étendus) dans le zip.
echo "==> Archive à envoyer"
archive_failed() {
    rm -f "$ZIP"
    echo "ÉCHEC : l’archive n’a pas pu être vérifiée ($1). Archive non vérifiée supprimée." >&2
    exit 1
}
ditto -c -k --norsrc --noextattr --keepParent "$APP" "$ZIP"
# Liste lue d'abord : avec pipefail, « unzip | grep -q » échouerait (SIGPIPE) même en cas de correspondance.
ENTRIES="$(unzip -Z1 "$ZIP")" || archive_failed "lecture de la liste des entrées"
if grep -qE '(^|/)\._' <<< "$ENTRIES"; then archive_failed "entrées ._* présentes"; fi
CHECK="$(mktemp -d)" || archive_failed "création du dossier temporaire de vérification"
mkdir "$CHECK/ditto" "$CHECK/unzip" || archive_failed "création des dossiers d’extraction"
ditto -x -k "$ZIP" "$CHECK/ditto" || archive_failed "extraction par ditto"
codesign --verify --deep --strict "$CHECK/ditto/JournalAppels.app" || archive_failed "signature après extraction par ditto"
/usr/bin/unzip -q "$ZIP" -d "$CHECK/unzip" || archive_failed "extraction par unzip"
codesign --verify --deep --strict "$CHECK/unzip/JournalAppels.app" || archive_failed "signature après extraction par unzip"
rm -rf "$CHECK"; CHECK=""
ZIP_VERIFIED=1
echo "Archive prête et vérifiée (ditto et unzip) : $ZIP"
