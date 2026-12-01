#!/bin/bash
# Reconstruit l'application (et, avec « test », lance les tests automatisés).
# Usage : ./build.sh          -> build/JournalAppels.app
#         ./build.sh test     -> application + tests sur des .xlsx synthétiques
# Prérequis : les seuls Command Line Tools (swiftc, codesign, plutil, zip, unzip, curl, shasum, tar).
# Sparkle (mises à jour) n'est pas versionné : l'archive officielle est téléchargée une fois dans
# Vendor/ (ignoré par git), son SHA-256 est vérifié avant toute extraction, à chaque construction.
# Variable d'essai local seulement : JOURNAL_APPELS_VERSION=<n> remplace le contenu du fichier VERSION
# (versions de test) ; une publication passe par release.sh, qui l'interdit.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD="$ROOT/build"
APP="$BUILD/JournalAppels.app"
TARGET="arm64-apple-macos13.0"
SWIFTFLAGS=(-O -swift-version 5 -target "$TARGET")

# Version : source unique, le fichier VERSION (reportée dans CFBundleShortVersionString et CFBundleVersion).
APP_VERSION="${JOURNAL_APPELS_VERSION:-$(tr -d ' \t\r\n' < "$ROOT/VERSION")}"
if ! [[ "$APP_VERSION" =~ ^[0-9]+(\.[0-9]+){0,3}$ ]]; then
    echo "ÉCHEC : version invalide « $APP_VERSION » (attendu : chiffres séparés par des points, ex. 1.2.0)." >&2
    exit 1
fi

# Sparkle : version et empreinte épinglées (Releases de github.com/sparkle-project/Sparkle).
SPARKLE_VERSION="2.10.1"
SPARKLE_SHA256="1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27"
SPARKLE_URL="https://github.com/sparkle-project/Sparkle/releases/download/$SPARKLE_VERSION/Sparkle-$SPARKLE_VERSION.tar.xz"
VENDOR="$ROOT/Vendor"
SPARKLE_ARCHIVE="$VENDOR/Sparkle-$SPARKLE_VERSION.tar.xz"
SPARKLE_PART="$SPARKLE_ARCHIVE.part"
# Extrait à neuf à chaque construction depuis l'archive vérifiée (outils : build/sparkle/bin).
SPARKLE_DIR="$BUILD/sparkle"

ZIP="$BUILD/JournalAppels.zip"
CHECK=""
ZIP_VERIFIED=0
# Quoi qu'il arrive (échec, interruption), le dossier de vérification est supprimé,
# et l'archive aussi tant qu'elle n'est pas marquée vérifiée.
cleanup() {
    if [ -n "$CHECK" ]; then rm -rf "$CHECK"; fi
    rm -f "$SPARKLE_PART"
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

sha256_of() { shasum -a 256 "$1" | awk '{print $1}'; }

echo "==> Sparkle $SPARKLE_VERSION (archive officielle, SHA-256 vérifié)"
mkdir -p "$VENDOR"
if [ -e "$SPARKLE_ARCHIVE" ]; then
    GOT="$(sha256_of "$SPARKLE_ARCHIVE")"
    if [ "$GOT" != "$SPARKLE_SHA256" ]; then
        echo "ÉCHEC : $SPARKLE_ARCHIVE ne correspond pas à l'empreinte épinglée." >&2
        echo "  attendu : $SPARKLE_SHA256" >&2
        echo "  obtenu  : $GOT" >&2
        echo "Supprimez ce fichier pour le télécharger de nouveau." >&2
        exit 1
    fi
    echo "Archive déjà présente et vérifiée : pas de téléchargement."
else
    rm -f "$SPARKLE_PART"
    if ! curl -fsSL --proto '=https' --tlsv1.2 --retry 2 -o "$SPARKLE_PART" "$SPARKLE_URL"; then
        echo "ÉCHEC : téléchargement de Sparkle impossible ($SPARKLE_URL)." >&2
        exit 1
    fi
    GOT="$(sha256_of "$SPARKLE_PART")"
    if [ "$GOT" != "$SPARKLE_SHA256" ]; then
        rm -f "$SPARKLE_PART"
        echo "ÉCHEC : l'archive téléchargée ne correspond pas à l'empreinte épinglée (rien n'a été extrait)." >&2
        echo "  attendu : $SPARKLE_SHA256" >&2
        echo "  obtenu  : $GOT" >&2
        exit 1
    fi
    mv "$SPARKLE_PART" "$SPARKLE_ARCHIVE"
    echo "Archive téléchargée et vérifiée : $SPARKLE_ARCHIVE"
fi
rm -rf "$SPARKLE_DIR"
mkdir -p "$SPARKLE_DIR"
tar -xJf "$SPARKLE_ARCHIVE" -C "$SPARKLE_DIR" ./Sparkle.framework ./bin ./LICENSE
if ! cmp -s "$SPARKLE_DIR/LICENSE" "$ROOT/LICENSES/Sparkle.txt"; then
    echo "ÉCHEC : LICENSES/Sparkle.txt diffère de la licence de Sparkle $SPARKLE_VERSION ; mettez-le à jour." >&2
    exit 1
fi

echo "==> Compilation de l'application (version $APP_VERSION)"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/fr.lproj" "$APP/Contents/Frameworks" "$APP/Contents/Resources/LICENSES"
# Liaison FAIBLE : sans Sparkle.framework (absent ou abîmé), l'application démarre et compte quand même.
swiftc "${SWIFTFLAGS[@]}" \
    -F "$SPARKLE_DIR" -Xlinker -weak_framework -Xlinker Sparkle -Xfrontend -disable-autolink-framework -Xfrontend Sparkle \
    -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
    "$ROOT"/Sources/Core/*.swift "$ROOT"/Sources/Logo/*.swift "$ROOT"/Sources/App/*.swift \
    -o "$APP/Contents/MacOS/JournalAppels"
# ditto conserve les liens symboliques du framework (sinon sa signature casse).
ditto "$SPARKLE_DIR/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
cp "$ROOT/LICENSES/Sparkle.txt" "$APP/Contents/Resources/LICENSES/Sparkle.txt"

echo "==> Icône (dessinée par code : Sources/Logo/Logo.swift)"
swiftc "${SWIFTFLAGS[@]}" "$ROOT"/Sources/Logo/*.swift "$ROOT"/Tools/make-icon/main.swift -o "$BUILD/make-icon"
rm -rf "$BUILD/AppIcon.iconset"
"$BUILD/make-icon" "$BUILD/AppIcon.iconset"
iconutil -c icns "$BUILD/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
cp "$BUILD/AppIcon.iconset/icon_512x512.png" "$BUILD/AppIcon-512.png"

plutil -lint "$ROOT/Resources/Info.plist" >/dev/null
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$APP_VERSION" "$APP/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$APP_VERSION" "$APP/Contents/Info.plist"
for KEY in SUFeedURL SUPublicEDKey; do
    if ! VALUE="$(plutil -extract "$KEY" raw "$APP/Contents/Info.plist" 2>/dev/null)" || [ -z "$VALUE" ]; then
        echo "ÉCHEC : clé $KEY absente ou vide dans Info.plist." >&2
        exit 1
    fi
done
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "==> Signature ad hoc (composants de Sparkle, puis le framework, puis l'application)"
# Pas de --deep à la signature (chaque composant garde ses propres réglages) ; pas de --options runtime.
FW="$APP/Contents/Frameworks/Sparkle.framework"
codesign --force --sign - "$FW/Versions/B/XPCServices/Installer.xpc"
codesign --force --sign - --preserve-metadata=entitlements "$FW/Versions/B/XPCServices/Downloader.xpc"
codesign --force --sign - "$FW/Versions/B/Autoupdate"
codesign --force --sign - "$FW/Versions/B/Updater.app"
codesign --force --sign - "$FW"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
for SIGNED in "$FW/Versions/B/XPCServices/Installer.xpc" "$FW/Versions/B/XPCServices/Downloader.xpc" \
              "$FW/Versions/B/Autoupdate" "$FW/Versions/B/Updater.app" "$FW" "$APP"; do
    FLAGS="$(codesign -dv "$SIGNED" 2>&1 | grep -E '^CodeDirectory' || true)"
    if [[ "$FLAGS" != *"(adhoc)"* ]]; then
        echo "ÉCHEC : signature inattendue pour $SIGNED : $FLAGS" >&2
        exit 1
    fi
done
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
    "$BUILD/tests-runner" "$BUILD/fixtures" "$APP/Contents/MacOS/JournalAppels" "$APP_VERSION"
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
