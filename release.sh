#!/bin/bash
# Prépare une version : construction + tests, archive signée EdDSA (clé du trousseau), appcast.xml à jour.
# Usage : ./release.sh <version> [--notes "texte"] [--publish]
#   sans --publish : rien ne quitte ce Mac ; l'archive signée est dans build/release/<version>/
#                    et appcast.xml est modifié (non validé), pour relecture.
#   --publish      : en plus, commit de appcast.xml, étiquette v<version>, envoi de l'étiquette,
#                    publication GitHub de l'archive signée (gh release create), puis push de main.
# Préalables : arbre git propre, fichier VERSION égal à <version> et validé (commit),
# version jamais publiée (ni étiquette, ni entrée dans appcast.xml, ni release GitHub).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"
REPO="tourneur-maxime/journal-appels"
APPCAST="$ROOT/appcast.xml"
MARKER="<!-- release.sh insère chaque nouvelle version sous cette ligne"

fail() { echo "ÉCHEC : $*" >&2; exit 1; }
usage() { echo "Usage : ./release.sh <version> [--notes \"texte\"] [--publish]" >&2; exit 2; }

VERSION=""
NOTES=""
PUBLISH=0
while [ $# -gt 0 ]; do
    case "$1" in
        --publish) PUBLISH=1 ;;
        --notes) [ $# -ge 2 ] || usage; NOTES="$2"; shift ;;
        -*) usage ;;
        *) [ -z "$VERSION" ] || usage; VERSION="$1" ;;
    esac
    shift
done
[ -n "$VERSION" ] || usage
[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+){0,3}$ ]] || fail "version invalide « $VERSION » (ex. 1.2.0)."
[ -z "${JOURNAL_APPELS_VERSION:-}" ] || fail "JOURNAL_APPELS_VERSION est réservée aux essais locaux : retirez-la."
[ -n "$NOTES" ] || NOTES="Version $VERSION."

echo "==> Contrôles préalables"
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || fail "pas dans un dépôt git."
[ -z "$(git status --porcelain)" ] || fail "l'arbre git n'est pas propre (git status) : validez ou annulez d'abord."
FILE_VERSION="$(tr -d ' \t\r\n' < "$ROOT/VERSION")"
[ "$FILE_VERSION" = "$VERSION" ] || fail "le fichier VERSION contient « $FILE_VERSION » : mettez-y $VERSION et validez (commit) avant."
if git rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null; then fail "l'étiquette v$VERSION existe déjà."; fi
grep -qF "<sparkle:version>$VERSION</sparkle:version>" "$APPCAST" && fail "la version $VERSION figure déjà dans appcast.xml."
[ "$(grep -cF "$MARKER" "$APPCAST")" = 1 ] || fail "repère d'insertion absent ou multiple dans appcast.xml."
if [ "$PUBLISH" = 1 ]; then
    command -v gh >/dev/null || fail "gh (GitHub CLI) est requis pour --publish."
    [ "$(git rev-parse --abbrev-ref HEAD)" = main ] || fail "--publish se lance depuis la branche main."
    git remote get-url origin >/dev/null 2>&1 || fail "aucun remote « origin »."
    if gh release view "v$VERSION" --repo "$REPO" >/dev/null 2>&1; then fail "la release v$VERSION existe déjà sur GitHub."; fi
    if git ls-remote --exit-code --tags origin "refs/tags/v$VERSION" >/dev/null 2>&1; then fail "l'étiquette v$VERSION existe déjà sur origin."; fi
fi

echo "==> Construction et tests (version $VERSION)"
"$ROOT/build.sh" test

BIN="$ROOT/build/sparkle/bin"
OUT="$ROOT/build/release/$VERSION"
ZIP="$OUT/JournalAppels.zip"
rm -rf "$OUT"
mkdir -p "$OUT"
# Copie hors de build/JournalAppels.zip : toute nouvelle construction refait ce fichier, et la signature ne vaudrait plus.
cp "$ROOT/build/JournalAppels.zip" "$ZIP"

echo "==> Clé publique : trousseau = Info.plist"
KEYCHAIN_PUB="$(timeout 120 "$BIN/generate_keys" -p)" || fail "clé EdDSA introuvable dans le trousseau (ou accès refusé)."
PLIST_PUB="$(plutil -extract SUPublicEDKey raw "$ROOT/Resources/Info.plist")"
[ "$KEYCHAIN_PUB" = "$PLIST_PUB" ] || fail "la clé du trousseau ne correspond pas à SUPublicEDKey de Resources/Info.plist."

echo "==> Signature EdDSA de l'archive"
ATTRS="$(timeout 120 "$BIN/sign_update" "$ZIP")" || fail "sign_update a échoué (clé absente, accès au trousseau refusé ou délai dépassé)."
SIGNATURE="$(sed -n 's/.*sparkle:edSignature="\([^"]*\)".*/\1/p' <<< "$ATTRS")"
LENGTH="$(sed -n 's/.*length="\([0-9]*\)".*/\1/p' <<< "$ATTRS")"
[ -n "$SIGNATURE" ] && [ -n "$LENGTH" ] || fail "sortie de sign_update inattendue : $ATTRS"
[ "$LENGTH" = "$(stat -f %z "$ZIP")" ] || fail "taille annoncée ($LENGTH) ≠ taille de l'archive."
timeout 120 "$BIN/sign_update" --verify "$ZIP" "$SIGNATURE" >/dev/null || fail "la signature produite ne se vérifie pas."
printf '%s\n' "$SIGNATURE" > "$OUT/edSignature.txt"

echo "==> appcast.xml"
xml_escape() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }
NOTES_XML="$(printf '%s' "$NOTES" | xml_escape)"
URL="https://github.com/$REPO/releases/download/v$VERSION/JournalAppels.zip"
PUBDATE="$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')"
ITEM="$(mktemp)"
NEW="$(mktemp)"
trap 'rm -f "$ITEM" "$NEW"' EXIT
cat > "$ITEM" <<EOF
    <item>
      <title>Version $VERSION</title>
      <pubDate>$PUBDATE</pubDate>
      <sparkle:version>$VERSION</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>13.0.0</sparkle:minimumSystemVersion>
      <sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>
      <description><![CDATA[<p>$NOTES_XML</p>]]></description>
      <enclosure url="$URL" length="$LENGTH" type="application/octet-stream" sparkle:edSignature="$SIGNATURE"/>
    </item>
EOF
awk -v marker="$MARKER" -v item="$ITEM" '
    { print }
    index($0, marker) { while ((getline line < item) > 0) print line; close(item) }
' "$APPCAST" > "$NEW"
xmllint --noout "$NEW" || fail "appcast.xml produit invalide (xmllint)."
cp "$NEW" "$APPCAST"
echo "Archive signée : $ZIP ($LENGTH octets)"
echo "appcast.xml mis à jour (version $VERSION -> $URL)"

if [ "$PUBLISH" != 1 ]; then
    echo
    echo "Rien n'a été publié. Pour publier : annulez la modification (git checkout -- appcast.xml),"
    echo "puis relancez ./release.sh $VERSION --publish."
    exit 0
fi

echo "==> Publication"
git add appcast.xml
git commit -m "Release v$VERSION"
git tag -a "v$VERSION" -m "v$VERSION"
# Ordre : l'archive est en ligne AVANT que le flux (main) ne l'annonce.
git push origin "refs/tags/v$VERSION"
gh release create "v$VERSION" "$ZIP" --repo "$REPO" --verify-tag \
    --title "Journal d’appels $VERSION" --notes "$NOTES"
git push origin main
echo "Publié : v$VERSION ($URL)"
