#!/bin/bash
# Prépare une version : construction + tests, archive signée EdDSA (clé du trousseau), appcast.xml à jour.
# Usage : ./release.sh <version> [--notes "texte"] [--publish]
#   sans --publish : rien ne quitte ce Mac ; l'archive signée est dans build/release/<version>/
#                    et appcast.xml est modifié (non validé), pour relecture.
#   --publish      : en plus, publie vers tourneur-maxime/journal-appels ET NULLE PART AILLEURS :
#                    étiquette v<version> (locale puis en ligne), release GitHub avec l'archive signée,
#                    commit de appcast.xml, push de main. L'archive est en ligne avant que le flux l'annonce.
# Préalables : arbre git propre, fichier VERSION égal à <version> et validé (commit),
# version jamais publiée (ni étiquette, ni entrée dans appcast.xml, ni release GitHub).
# Tout ce qui peut raisonnablement échouer est contrôlé AVANT la première écriture en ligne ;
# en cas d'échec pendant la publication, le script affiche la reprise exacte (voir aussi README).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"
REPO="tourneur-maxime/journal-appels"
GH_ACCOUNT="tourneur-maxime"
# Hôte épinglé pour gh (GH_HOST ou une configuration ne peuvent pas rediriger vers un autre serveur).
GH_REPO="github.com/$REPO"
# Seule adresse acceptée pour origin (lecture ET envoi), après réécritures insteadOf/pushInsteadOf.
# HTTPS uniquement : en SSH, l'hôte réellement contacté dépendrait de core.sshCommand, GIT_SSH(_COMMAND)
# ou ~/.ssh/config, que ce script ne peut pas contrôler ; en HTTPS, le certificat de github.com fait foi.
ALLOWED_URL_RE='^https://github\.com/tourneur-maxime/journal-appels(\.git)?$'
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
TAG="v$VERSION"

echo "==> Contrôles préalables (aucune écriture)"
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || fail "pas dans un dépôt git."
# Identité des commits et étiquettes publics : jamais une adresse personnelle. git var donne l'identité
# effective (configuration locale ou globale, et variables GIT_AUTHOR_EMAIL / GIT_COMMITTER_EMAIL).
NOREPLY_RE='<[^<>]+@users\.noreply\.github\.com> [0-9]+ [+-][0-9]{4}$'
for IDENT_VAR in GIT_AUTHOR_IDENT GIT_COMMITTER_IDENT; do
    IDENT="$(git var "$IDENT_VAR" 2>/dev/null)" || fail "identité git absente ($IDENT_VAR) : configurez user.email dans ce dépôt."
    [[ "$IDENT" =~ $NOREPLY_RE ]] \
        || fail "l'adresse effective de $IDENT_VAR n'est pas une adresse …@users.noreply.github.com (configuration du dépôt, globale ou variable GIT_AUTHOR_EMAIL / GIT_COMMITTER_EMAIL) ; corrigez : git config user.email <id>+<compte>@users.noreply.github.com"
done
# Fichier de clé privée oublié dans l'arbre (sauvegarde generate_keys -x) : jamais à côté du dépôt.
SECRETS="$(find "$ROOT" -path "$ROOT/.git" -prune -o \( -iname 'cle-sparkle*' -o -iname '*.key' -o -iname '*.pem' \
    -o -iname '*private*key*' -o -iname '*.seed' \) -print)"
[ -z "$SECRETS" ] || fail "fichier ressemblant à une clé privée dans le dépôt, à déplacer hors du dépôt d'abord :
$SECRETS"
[ -z "$(git status --porcelain)" ] || fail "l'arbre git n'est pas propre (git status) : validez ou annulez d'abord."
FILE_VERSION="$(tr -d ' \t\r\n' < "$ROOT/VERSION")"
[ "$FILE_VERSION" = "$VERSION" ] || fail "le fichier VERSION contient « $FILE_VERSION » : mettez-y $VERSION et validez (commit) avant."
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then fail "l'étiquette $TAG existe déjà."; fi
grep -qF "<sparkle:version>$VERSION</sparkle:version>" "$APPCAST" && fail "la version $VERSION figure déjà dans appcast.xml."
[ "$(grep -cF "$MARKER" "$APPCAST")" = 1 ] || fail "repère d'insertion absent ou multiple dans appcast.xml."

PUSH_URL=""
FETCH_URL=""
GH_BIN=""
# Commandes git en ligne : HTTPS seul (aucun autre protocole, certificat vérifié), identifiants fournis
# par gh pour ces seules commandes (aucune configuration modifiée), réglages ssh et variables neutralisés.
gitnet() {
    env -u GIT_SSH -u GIT_SSH_COMMAND -u GIT_SSL_NO_VERIFY -u GIT_ASKPASS -u GIT_PROXY_COMMAND \
        git -c protocol.allow=never -c protocol.https.allow=always -c http.sslVerify=true \
            -c core.sshCommand=/usr/bin/false \
            -c credential.helper= -c credential.https://github.com.helper= \
            -c "credential.https://github.com.helper=!\"$GH_BIN\" auth git-credential" "$@"
}
if [ "$PUBLISH" = 1 ]; then
    [ "$(git rev-parse --abbrev-ref HEAD)" = main ] || fail "--publish se lance depuis la branche main."

    # 1. Destination : origin (toutes ses adresses de lecture et d'envoi, réécritures appliquées par git).
    FETCH_URLS="$(git remote get-url --all origin 2>/dev/null)" || fail "aucun remote « origin »."
    PUSH_URLS="$(git remote get-url --push --all origin 2>/dev/null)" || fail "aucun remote « origin »."
    while IFS= read -r u; do
        [[ "$u" =~ $ALLOWED_URL_RE ]] || fail "adresse de lecture de origin refusée : « $u » (seule https://github.com/$REPO est permise)."
    done <<< "$FETCH_URLS"
    while IFS= read -r u; do
        [[ "$u" =~ $ALLOWED_URL_RE ]] || fail "adresse d'envoi de origin refusée : « $u » (pushurl ou réécriture ; seule https://github.com/$REPO est permise)."
    done <<< "$PUSH_URLS"
    [ "$(wc -l <<< "$PUSH_URLS" | tr -d ' ')" = 1 ] || fail "origin a plusieurs adresses d'envoi : une seule est permise."
    PUSH_URL="$PUSH_URLS"
    FETCH_URL="$(head -n 1 <<< "$FETCH_URLS")"
    # Les envois se font vers cette adresse explicite ; aucune règle url.<x>.insteadOf / pushInsteadOf
    # ne doit pouvoir la réécrire au moment de l'envoi.
    while read -r _key value; do
        [ -n "$value" ] || continue
        case "$PUSH_URL" in "$value"*) fail "une règle git « $_key » réécrirait $PUSH_URL : retirez-la avant de publier." ;; esac
        case "$FETCH_URL" in "$value"*) fail "une règle git « $_key » réécrirait $FETCH_URL : retirez-la avant de publier." ;; esac
    done < <(git config --get-regexp '^url\..*\.(insteadof|pushinsteadof)$' || true)

    # 2. Signature git (commit.gpgsign / tag.gpgsign de la configuration globale) : essai sans rien enregistrer.
    if [ "$(git config --bool commit.gpgsign || true)" = true ] || [ "$(git config --bool tag.gpgsign || true)" = true ]; then
        if ! SIGN_ERR="$(git commit-tree -S "HEAD^{tree}" -p HEAD -m "release.sh: essai de signature" 2>&1 >/dev/null)"; then
            fail "la signature des commits et étiquettes échoue (clé absente de l'agent SSH ou GPG ?) :
$SIGN_ERR
Chargez la clé (par exemple ssh-add), vérifiez avec : git commit-tree -S HEAD^{tree} -p HEAD -m essai
puis relancez. Rien n'a été écrit."
        fi
    fi
    # 3. GitHub CLI : présent, connecté, sur le bon compte.
    command -v gh >/dev/null || fail "gh (GitHub CLI) est requis pour --publish."
    gh auth status --hostname github.com >/dev/null 2>&1 \
        || fail "gh n'est pas connecté à github.com (gh auth login), ou le réseau est indisponible."
    LOGIN="$(gh api --hostname github.com user --jq .login 2>&1)" || fail "gh ne peut pas lire le compte actif : $LOGIN"
    [ "$LOGIN" = "$GH_ACCOUNT" ] || fail "gh est connecté en « $LOGIN » ; attendu : $GH_ACCOUNT (gh auth switch)."
    GH_BIN="$(command -v gh)"

    # 4. La release ne doit pas exister ; une erreur de gh n'est PAS lue comme « absente ».
    if RV_OUT="$(gh release view "$TAG" --repo "$GH_REPO" --json tagName 2>&1)"; then
        fail "la release $TAG existe déjà sur GitHub."
    elif ! grep -qi "release not found" <<< "$RV_OUT"; then
        fail "gh release view a échoué (dépôt introuvable, réseau, droits ?) : $RV_OUT"
    fi

    # 5. L'étiquette ne doit pas être en ligne (code 2 = absente ; autre code = erreur réseau).
    set +e
    gitnet ls-remote --exit-code "$FETCH_URL" "refs/tags/$TAG" >/dev/null 2>&1
    LS_CODE=$?
    set -e
    [ "$LS_CODE" != 0 ] || fail "l'étiquette $TAG existe déjà en ligne."
    [ "$LS_CODE" = 2 ] || fail "lecture du dépôt en ligne impossible (git ls-remote, code $LS_CODE)."

    # 6. Envoi possible (authentification, avance rapide de main) : essai à blanc, rien n'est écrit.
    DRY="$(gitnet push --dry-run --porcelain "$PUSH_URL" "HEAD:refs/heads/main" 2>&1)" \
        || fail "l'envoi de main serait refusé (authentification, ou main en ligne a avancé : git pull d'abord) :
$DRY"

    echo "Destination vérifiée : $PUSH_URL (compte gh : $LOGIN)"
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
KEYCHAIN_PUB="$(timeout 60 "$BIN/generate_keys" -p)" || fail "clé EdDSA introuvable dans le trousseau (ou accès refusé)."
PLIST_PUB="$(plutil -extract SUPublicEDKey raw "$ROOT/Resources/Info.plist")"
[ "$KEYCHAIN_PUB" = "$PLIST_PUB" ] || fail "la clé du trousseau ne correspond pas à SUPublicEDKey de Resources/Info.plist."

echo "==> Signature EdDSA de l'archive"
ATTRS="$(timeout 60 "$BIN/sign_update" "$ZIP")" \
    || fail "sign_update a échoué (clé absente, accès au trousseau refusé, ou fenêtre du trousseau sans réponse en 60 s)."
SIGNATURE="$(sed -n 's/.*sparkle:edSignature="\([^"]*\)".*/\1/p' <<< "$ATTRS")"
LENGTH="$(sed -n 's/.*length="\([0-9]*\)".*/\1/p' <<< "$ATTRS")"
[ -n "$SIGNATURE" ] && [ -n "$LENGTH" ] || fail "sortie de sign_update inattendue."
[ "$LENGTH" = "$(stat -f %z "$ZIP")" ] || fail "taille annoncée ($LENGTH) ≠ taille de l'archive."
timeout 60 "$BIN/sign_update" --verify "$ZIP" "$SIGNATURE" >/dev/null || fail "la signature produite ne se vérifie pas."
printf '%s\n' "$SIGNATURE" > "$OUT/edSignature.txt"

echo "==> appcast.xml"
xml_escape() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }
NOTES_XML="$(printf '%s' "$NOTES" | xml_escape)"
URL="https://github.com/$REPO/releases/download/$TAG/JournalAppels.zip"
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

# Reprise après un échec à l'étape $1 (commandes à lancer depuis la racine du dépôt).
# Ne relancez ni build.sh ni release.sh avant d'avoir fini : l'archive publiée doit être celle de $OUT,
# dont la signature est dans appcast.xml.
recover() {
    local step="$1"
    echo >&2
    echo "ÉCHEC à l'étape $step de la publication. Reprise exacte (depuis la racine du dépôt) :" >&2
    case "$step" in
        1) echo "  Rien n'est en ligne. git checkout -- appcast.xml ; corrigez la cause ; ./release.sh $VERSION --publish" >&2 ;;
        2) echo "  Rien n'est en ligne (vérifiez : git ls-remote $FETCH_URL refs/tags/$TAG ne doit rien afficher)." >&2
           echo "  git tag -d $TAG ; git checkout -- appcast.xml ; corrigez la cause ; ./release.sh $VERSION --publish" >&2
           echo "  Si l'étiquette est pourtant en ligne, suivez la reprise de l'étape 3." >&2 ;;
        3|4) echo "  L'étiquette $TAG est en ligne ; la release est absente ou incomplète ; le flux n'annonce rien." >&2
           echo "  gh release view $TAG --repo $GH_REPO" >&2
           echo "  - release absente : gh release create $TAG \"$ZIP\" --repo $GH_REPO --verify-tag --title \"Journal d’appels $VERSION\" --notes \"$NOTES\"" >&2
           echo "  - release sans archive ou archive de mauvaise taille : gh release upload $TAG \"$ZIP\" --repo $GH_REPO --clobber" >&2
           echo "  puis : git add appcast.xml && git commit -m \"Release $TAG\" && git push $PUSH_URL HEAD:refs/heads/main" >&2 ;;
        5) echo "  La release est en ligne ; le flux ne l'annonce pas encore (personne n'est mis à jour)." >&2
           echo "  Corrigez la cause (signature : ssh-add), puis : git add appcast.xml && git commit -m \"Release $TAG\"" >&2
           echo "  puis : git push $PUSH_URL HEAD:refs/heads/main" >&2 ;;
        6) echo "  Le commit « Release $TAG » est local ; la release est en ligne ; le flux ne l'annonce pas encore." >&2
           echo "  git push $PUSH_URL HEAD:refs/heads/main" >&2
           echo "  (si refusé car main a avancé : git pull --rebase $FETCH_URL main, puis le même git push)" >&2 ;;
    esac
    exit 1
}

echo "==> Publication vers $PUSH_URL"
echo "-- 1/6 étiquette locale $TAG"
git tag -a "$TAG" -m "$TAG" HEAD || recover 1
echo "-- 2/6 envoi de l'étiquette"
gitnet push "$PUSH_URL" "refs/tags/$TAG:refs/tags/$TAG" || recover 2
echo "-- 3/6 release GitHub avec l'archive signée"
gh release create "$TAG" "$ZIP" --repo "$GH_REPO" --verify-tag \
    --title "Journal d’appels $VERSION" --notes "$NOTES" || recover 3
echo "-- 4/6 contrôle de l'archive en ligne"
ONLINE_SIZE="$(gh release view "$TAG" --repo "$GH_REPO" --json assets \
    --jq '.assets[] | select(.name == "JournalAppels.zip") | .size' 2>/dev/null)" || recover 4
[ "$ONLINE_SIZE" = "$LENGTH" ] || recover 4
echo "-- 5/6 commit de appcast.xml"
{ git add appcast.xml && git commit -m "Release $TAG"; } || recover 5
echo "-- 6/6 envoi de main (le flux annonce la version)"
gitnet push "$PUSH_URL" "HEAD:refs/heads/main" || recover 6
echo "Publié : $TAG ($URL)"
