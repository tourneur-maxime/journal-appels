#!/bin/bash
# Génère des classeurs .xlsx SYNTHÉTIQUES (aucune donnée réelle) dans le dossier donné.
# Usage : Tests/make-fixtures.sh <dossier-de-sortie>
set -euo pipefail
OUT="$1"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

NS='xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"'
NSR='xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"'
REL='http://schemas.openxmlformats.org/officeDocument/2006/relationships'

# skeleton <dir> [single] : parties communes (classeur à deux feuilles, rels dans le désordre,
# première feuille = worksheets/donnees.xml via rId7 ; seconde = feuille leurre).
# Avec « single », le classeur ne déclare que la première feuille.
skeleton() {
    local d="$1"
    local leurre='<sheet name="Leurre" sheetId="1" r:id="rId2"/>'
    [ "${2:-}" = "single" ] && leurre=""
    mkdir -p "$d/_rels" "$d/xl/_rels" "$d/xl/worksheets"
    cat > "$d/[Content_Types].xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/></Types>
EOF
    cat > "$d/_rels/.rels" <<EOF
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="$REL/officeDocument" Target="xl/workbook.xml"/></Relationships>
EOF
    cat > "$d/xl/workbook.xml" <<EOF
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<workbook $NS $NSR><sheets><sheet name="Appels synthétiques" sheetId="3" r:id="rId7"/>$leurre</sheets></workbook>
EOF
    cat > "$d/xl/_rels/workbook.xml.rels" <<EOF
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId2" Type="$REL/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId4" Type="$REL/sharedStrings" Target="sharedStrings.xml"/><Relationship Id="rId7" Type="$REL/worksheet" Target="/xl/worksheets/donnees.xml"/></Relationships>
EOF
    # Feuille leurre : si elle était lue, on compterait 5 appels sur 0999999999.
    cat > "$d/xl/worksheets/sheet1.xml" <<EOF
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<worksheet $NS><sheetData>
<row r="1"><c r="C1" t="inlineStr"><is><t>Type</t></is></c><c r="J1" t="inlineStr"><is><t>SDA</t></is></c><c r="X1" t="inlineStr"><is><t>Tag</t></is></c><c r="Y1" t="inlineStr"><is><t>Note</t></is></c></row>
<row r="2"><c r="C2" t="inlineStr"><is><t>entrant</t></is></c><c r="J2" t="inlineStr"><is><t>0999999999</t></is></c></row>
<row r="3"><c r="C3" t="inlineStr"><is><t>entrant</t></is></c><c r="J3" t="inlineStr"><is><t>0999999999</t></is></c></row>
<row r="4"><c r="C4" t="inlineStr"><is><t>entrant</t></is></c><c r="J4" t="inlineStr"><is><t>0999999999</t></is></c></row>
<row r="5"><c r="C5" t="inlineStr"><is><t>entrant</t></is></c><c r="J5" t="inlineStr"><is><t>0999999999</t></is></c></row>
<row r="6"><c r="C6" t="inlineStr"><is><t>entrant</t></is></c><c r="J6" t="inlineStr"><is><t>0999999999</t></is></c></row>
</sheetData></worksheet>
EOF
}

zipdir() { # zipdir <dir> <nom.xlsx>
    (cd "$1" && zip -q -X -r "$OUT/$2" "[Content_Types].xml" _rels xl)
}

# Cellules : s <ref> <index> | n <ref> <valeur> | is <ref> <texte>
s()  { printf '<c r="%s" t="s"><v>%s</v></c>' "$1" "$2"; }
n()  { printf '<c r="%s"><v>%s</v></c>' "$1" "$2"; }
is() { printf '<c r="%s" t="inlineStr"><is><t xml:space="preserve">%s</t></is></c>' "$1" "$2"; }
# En-tête de référence de l'export (30 colonnes, A à AD), comme Sources/Core/Structure.swift.
REF=("Date" "Heure" "Type" "Numéro Appelant" "Identifiant" "Nom" "Numéro Appelé" "Identifiant Appelé"
     "Nom Appelé" "SDA" "Description" "Durée Totale" "Annonce" "File" "Sonnerie" "Composition" "Appel"
     "Comm" "Commn Externe" "Attente" "Nb Attente" "Après Transfert" "Facturable" "Tag" "Note"
     "Raison du rejet" "Debug" "Call Id" "Priorité" "Code Affaire")
LET=(A B C D E F G H I J K L M N O P Q R S T U V W X Y Z AA AB AC AD AE AF AG)
# hdrnames <intitulé>... : ligne 1 avec ces intitulés à partir de A (intitulé vide : cellule absente).
# HDR_ROW=<n> : écrit l'en-tête sur une autre ligne que la 1 (cas « en-têtes en ligne 2 »).
hdrnames() {
    local out="" i=0 name r="${HDR_ROW:-1}"
    for name in "$@"; do
        [ -n "$name" ] && out="$out$(is "${LET[$i]}$r" "$name")"
        i=$((i + 1))
    done
    printf '<row r="%s">%s</row>\n' "$r" "$out"
}
hdr() { hdrnames "${REF[@]}"; }

SHARED_STRINGS=$(cat <<'EOF'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" count="22" uniqueCount="22">
<si><t>Type</t></si>
<si><t>SDA</t></si>
<si><t>Tag</t></si>
<si><t>Note</t></si>
<si><t>entrant</t></si>
<si><t>sortant</t></si>
<si><t xml:space="preserve"> ENTRANT </t></si>
<si><t>Manqué</t></si>
<si><t>abandon</t></si>
<si><t>RÉPONDEUR</t></si>
<si><t>client npf</t></si>
<si><t xml:space="preserve"> xNFPx </t></si>
<si><t>Erreur de ligne</t></si>
<si><t>ERREUR LIGNE</t></si>
<si><t>NPF erreur ligne</t></si>
<si><t>0100000001</t></si>
<si><r><t xml:space="preserve">Note </t></r><r><rPr><b/></rPr><t>enrichie</t></r><rPh sb="0" eb="1"><t>PHONETIQUE</t></rPh></si>
<si><t>transfert</t></si>
<si><t>0100000003</t></si>
<si><t xml:space="preserve">  0100000001 </t></si>
<si><t>manque&#x301;</t></si>
<si><t>100000009</t></si>
</sst>
EOF
)

# ---------- main.xlsx : couvre chaque règle ----------
D="$WORK/main"; skeleton "$D"
printf '%s\n' "$SHARED_STRINGS" > "$D/xl/sharedStrings.xml"
{
    echo '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    echo "<worksheet $NS><dimension ref=\"A1:Y28\"/><sheetData>"
    hdr
    echo "<row r=\"2\">$(s C2 4)$(s J2 15)</row>"                       # entrant -> compté
    echo "<row r=\"3\">$(s C3 5)$(s J3 19)</row>"                       # sortant, SDA avec espaces -> compté
    echo "<row r=\"4\">$(s C4 6)$(s J4 15)</row>"                       # « ENTRANT » casse/espaces -> compté
    echo "<row r=\"5\">$(s C5 7)$(s J5 15)</row>"                       # Manqué -> retiré
    echo "<row r=\"6\">$(s C6 8)$(s J6 15)</row>"                       # abandon -> retiré
    echo "<row r=\"7\">$(s C7 9)$(s J7 15)</row>"                       # RÉPONDEUR -> retiré
    echo "<row r=\"8\">$(s C8 4)$(s J8 15)$(s X8 10)</row>"             # tag contient npf -> retiré
    echo "<row r=\"9\">$(s C9 5)$(s J9 15)$(s X9 11)</row>"             # tag contient NFP -> retiré
    echo "<row r=\"10\">$(s C10 7)$(s J10 18)$(s X10 12)$(s Y10 16)</row>"  # Erreur de ligne sur manqué -> à part
    echo "<row r=\"11\">$(s C11 4)$(s J11 15)$(s X11 13)$(is Y11 '=SOMME(A1)')</row>" # ERREUR LIGNE -> à part
    echo "<row r=\"12\">$(s C12 4)$(s J12 15)$(s X12 14)</row>"         # NPF + erreur ligne -> à part (priorité)
    echo "<row r=\"13\">$(s C13 4)$(n J13 100000002)</row>"             # SDA nombre 9 chiffres -> 0100000002
    echo "<row r=\"14\">$(s C14 4)$(is K14 Accueil)</row>"              # SDA absente -> « SDA vide - Accueil »
    echo "<row r=\"15\">$(is A15 lundi)$(is B15 x)$(s C15 5)$(is K15 ' Standard ')$(is L15 0999999999)$(is Y15 'note seule')</row>" # J et X vides au milieu -> « SDA vide - Standard »
    echo "<row r=\"16\">$(is C16 ' Entrant ')<c r=\"J16\" t=\"inlineStr\"><is><r><t>01000</t></r><r><t>00003</t></r></is></c></row>" # inlineStr enrichi
    echo "<row r=\"17\">$(s C17 5)$(s J17 18)</row>"                    # -> 0100000003
    echo '<row r="18"/>'                                                 # ligne vide -> ignorée
    echo "<row r=\"19\">$(s C19 17)$(s J19 15)</row>"                   # Type inattendu -> compté + avertissement
    echo "<row r=\"20\">$(s C20 20)$(s J20 15)</row>"                   # manqué décomposé (NFD) -> retiré
    echo "<row r=\"21\">$(s C21 5)$(s J21 21)</row>"                    # SDA texte 9 chiffres -> laissée telle quelle
    echo "<row r=\"22\">$(is X22 ' ')</row>"                            # que des espaces -> ligne vide
    echo "<row r=\"23\">$(is A23 mardi)</row>"                          # seulement A rempli, K vide -> « SDA vide »
    echo "<row r=\"24\">$(s C24 4)$(n J24 1.00000002E8)</row>"          # nombre en notation scientifique
    echo "<row r=\"25\">$(s C25 5)$(is K25 Accueil)</row>"              # 2e « Accueil » -> même groupe
    echo "<row r=\"26\">$(s C26 7)$(is K26 'Ligne coupée')$(is X26 'Erreur ligne')</row>" # erreur de ligne à SDA vide
    echo "<row r=\"27\">$(s C27 4)$(is J27 '   ')$(is K27 Accueil)</row>" # SDA faite d'espaces -> « SDA vide - Accueil »
    echo "<row r=\"28\">$(s C28 5)$(is K28 '=CMD()')</row>"             # Description de type formule
    echo '</sheetData></worksheet>'
} > "$D/xl/worksheets/donnees.xml"
zipdir "$D" main.xlsx

# ---------- long-description.xlsx : SDA vide avec une Description longue (affichage) ----------
D="$WORK/longdesc"; skeleton "$D"
printf '%s\n' "$SHARED_STRINGS" > "$D/xl/sharedStrings.xml"
LONG="Description synthétique assez longue pour tester l'affichage complet (environ 70)"
{
    echo "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet $NS><sheetData>"; hdr
    echo "<row r=\"2\">$(s C2 4)$(is K2 "$LONG")</row>"
    echo "<row r=\"3\">$(s C3 5)$(is K3 "$LONG")$(is X3 'Erreur de ligne')</row>"
    echo "<row r=\"4\">$(s C4 5)$(s J4 15)</row>"
    echo '</sheetData></worksheet>'
} > "$D/xl/worksheets/donnees.xml"
zipdir "$D" long-description.xlsx

# ---------- names.xlsx : nom du praticien par SDA (colonne I, noms inventés) ----------
D="$WORK/names"; skeleton "$D"
printf '%s\n' "$SHARED_STRINGS" > "$D/xl/sharedStrings.xml"
row() { # row <n> <Type> <Nom I> <SDA J> [Tag X] [Description K] [Call Id AB]
    printf '<row r="%s">%s' "$1" "$(is C$1 "$2")"
    [ -n "$3" ] && printf '%s' "$(is I$1 "$3")"
    [ -n "$4" ] && printf '%s' "$(is J$1 "$4")"
    [ -n "${6:-}" ] && printf '%s' "$(is K$1 "$6")"
    [ -n "${5:-}" ] && printf '%s' "$(is X$1 "$5")"
    [ -n "${7:-}" ] && printf '%s' "$(is AB$1 "$7")"
    printf '</row>\n'
}
{
    echo "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet $NS><sheetData>"; hdr
    row 2 entrant 'Alice MARTIN-Cardiologie' 0200000001                 # libellé unique
    row 3 répondeur ' Alice MARTIN-Cardiologie ' 0200000001             # même libellé (trim), ligne retirée
    row 4 sortant '0612345678' 0200000002                               # SDA n'ayant que des sortants
    row 5 sortant 'Nom Sur Sortant' 0200000002                          # libellé sur un sortant : ignoré
    row 6 entrant '+33 (0)6 12.34-56-78' 0200000003                     # numéro sur une ligne non sortante : ignoré
    row 7 manqué 'Bruno DURAND-Pédiatrie' 0200000003                    # libellé lu sur une ligne retirée (manqué)
    row 8 entrant 'Bruno DURAND-Pédiatrie' 0200000003 'NPF'             # libellé lu sur une ligne retirée (NPF)
    echo "<row r=\"9\">$(is C9 entrant)$(n I9 33612345678)$(is J9 0200000003)</row>"  # numéro en nombre : ignoré
    row 10 entrant 'Claire PETIT-Dermatologie' 0200000004               # deux libellés concurrents
    row 11 abandon 'Claire PETIT-Dermatologie' 0200000004
    row 12 entrant 'Dr Denis ROUX - Eva ROUX-Généraliste' 0200000004
    row 13 entrant 'Zacharie BLANC-ORL' 0200000005                      # égalité : ordre alphabétique
    row 14 entrant 'Albert NOIR-ORL' 0200000005
    row 15 entrant 'Hugo LEROY-Kiné' 0200000006 'Erreur ligne'          # libellé lu sur une ligne en erreur
    row 16 sortant '0700000000' 0200000006
    row 17 entrant 'Inès MOREL-Ophtalmo' '' '' 'Accueil'                # SDA vide : pas de nom
    row 18 sortant '' '' 'Erreur ligne' 'Accueil'                       # erreur de ligne à SDA vide
    row 19 entrant '=Faux Nom' 0200000007                               # nom de type formule (CSV)
    echo '</sheetData></worksheet>'
} > "$D/xl/worksheets/donnees.xml"
zipdir "$D" names.xlsx

# ---------- contrôles de structure (B1, A1 à A8) ----------
# struct <nom.xlsx> <single|double> <fonction qui écrit les lignes de données> <intitulés de la ligne 1>...
struct() {
    local name="$1" sheets="$2" body="$3"; shift 3
    local D="$WORK/${name%.xlsx}"
    if [ "$sheets" = "single" ]; then skeleton "$D" single; else skeleton "$D"; fi
    printf '%s\n' "$SHARED_STRINGS" > "$D/xl/sharedStrings.xml"
    { echo "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet $NS><sheetData>"; hdrnames "$@"; "$body"
      echo '</sheetData></worksheet>'; } > "$D/xl/worksheets/donnees.xml"
    zipdir "$D" "$name"
}
body_conform() {
    row 2 entrant 'Alice MARTIN-Cardio' 0300000001 '' '' id-01
    row 3 sortant '0611111111' 0300000001 '' '' id-02
    row 4 répondeur 'Alice MARTIN-Cardio' 0300000001 '' '' id-03
    row 5 manqué 'Bob DUPONT-ORL' 0300000002 'NPF' '' id-04
    row 6 abandon 'Bob DUPONT-ORL' 0300000002 '' '' id-05
    row 7 entrant 'Bob DUPONT-ORL' 0300000002 'Erreur ligne' '' id-06
    row 8 entrant 'Bob DUPONT-ORL' 0300000002 'NFP' '' id-07
    row 9 sortant '0622222222' 0300000002 '' '' id-08
}
body_one() { row 2 entrant 'Alice MARTIN-Cardio' 0300000001 '' '' id-01; }
body_anomalies() {
    row 2 transfert 'Alice MARTIN-Cardio' 0300000001 '' '' c-1              # A3 : Type nouveau, compté
    row 3 transfert '' 0300000001 'NPF' '' c-2                              # A3 : Type nouveau, retiré par tag
    row 4 entrant '' 0300000001 'Rappel client' '' c-3                      # A4 : Tag nouveau
    row 5 entrant '' 123456789 '' '' c-4                                    # A5 : SDA texte à 9 chiffres
    row 6 entrant '' 01234567890 '' '' c-5                                  # A5 : SDA à 11 chiffres
    row 7 sortant '' 0300000001 '' '' c-1                                   # A6 : Call Id en double
    echo "<row r=\"8\">$(is Y8 'Total général')</row>"                    # A8 : ni Type ni SDA
}
# Fichier conforme : une seule feuille, 30 colonnes, aucun avertissement.
struct conform.xlsx single body_conform "${REF[@]}"
# B1 : colonne insérée avant J (SDA, Description, Tag, Note décalées d'un cran).
struct shifted-sda.xlsx single body_one "${REF[@]:0:9}" "Nouvelle colonne" "${REF[@]:9}"
# B1 : colonne SDA supprimée.
struct missing-sda.xlsx single body_one "${REF[@]:0:9}" "${REF[@]:10}"
# A1 : colonne ajoutée en fin.
struct extra-col.xlsx single body_one "${REF[@]}" "Nouvelle colonne"
# A2 : colonne non utilisée renommée (L).
RENAMED=("${REF[@]}"); RENAMED[11]="Durée"
struct renamed-col.xlsx single body_one "${RENAMED[@]}"
# A3, A4, A5, A6, A8.
struct anomalies.xlsx single body_anomalies "${REF[@]}"

# A4 sur valeur exacte : Tags qui CONTIENNENT NPF / Erreur ligne sans être exactement ces valeurs.
body_tags() {
    row 2 entrant '' 0300000001 'Confirmé (pas NPF)' '' t-1     # retirée car contient NPF
    row 3 abandon '' 0300000001 'Confirmé (pas NPF)' '' t-2     # retirée par son Type
    row 4 entrant '' 0300000001 'Erreur ligne corrigée' '' t-3  # mise à part car contient Erreur ligne
    row 5 entrant '' 0300000001 ' npf ' '' t-4                  # valeur exacte (casse, espaces) : pas d'avertissement
    row 6 sortant '' 0300000001 'ERREUR DE LIGNE' '' t-5        # valeur exacte : pas d'avertissement
    row 7 entrant '' 0300000001 'Suivi' '' t-6                  # comptée normalement
}
struct tags.xlsx single body_tags "${REF[@]}"
# A6 impossible : AB n'est plus « Call Id ».
NOCALLID=("${REF[@]}"); NOCALLID[27]="Identifiant appel"
struct no-callid.xlsx single body_one "${NOCALLID[@]}"
# A1 : colonne ajoutée en fin dont l'intitulé reprend un intitulé de la référence.
struct dup-col.xlsx single body_one "${REF[@]}" "Date"
# Bandeau : avertissements assez longs pour déborder (défilement).
body_overflow() {
    local i
    for i in $(seq 2 61); do row "$i" "type inédit numéro $i" '' 0300000001 "étiquette inédite numéro $i pour le défilement" '' "o-$i"; done
}
struct overflow.xlsx single body_overflow "${REF[@]}"
# Blocage : ligne 1 vide, en-têtes en ligne 2.
D="$WORK/hdr2"; skeleton "$D" single
printf '%s\n' "$SHARED_STRINGS" > "$D/xl/sharedStrings.xml"
{ echo "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet $NS><sheetData>"; HDR_ROW=2 hdrnames "${REF[@]}"
  row 3 entrant 'Alice MARTIN-Cardio' 0300000001 '' '' id-01; echo '</sheetData></worksheet>'; } > "$D/xl/worksheets/donnees.xml"
zipdir "$D" header-row2.xlsx
# Blocage : première feuille vide, la seconde (« Leurre ») contient des données.
D="$WORK/emptyfirst"; skeleton "$D"
printf '%s\n' "$SHARED_STRINGS" > "$D/xl/sharedStrings.xml"
echo "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet $NS><sheetData/></worksheet>" > "$D/xl/worksheets/donnees.xml"
zipdir "$D" empty-first-sheet.xlsx

# ---------- bad-headers.xlsx : ligne 1 ressemble à une donnée, jamais comptée ----------
D="$WORK/badhdr"; skeleton "$D"
printf '%s\n' "$SHARED_STRINGS" > "$D/xl/sharedStrings.xml"
{
    echo "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet $NS><sheetData>"
    echo "<row r=\"1\">$(s C1 4)$(s J1 15)$(is X1 Etiquette)</row>"
    echo "<row r=\"2\">$(s C2 4)$(s J2 15)</row>"
    echo '</sheetData></worksheet>'
} > "$D/xl/worksheets/donnees.xml"
zipdir "$D" bad-headers.xlsx

# ---------- no-header-row.xlsx : pas de ligne 1 ----------
D="$WORK/nohdr"; skeleton "$D"
printf '%s\n' "$SHARED_STRINGS" > "$D/xl/sharedStrings.xml"
echo "<?xml version=\"1.0\"?><worksheet $NS><sheetData><row r=\"2\">$(s C2 5)$(s J2 18)</row></sheetData></worksheet>" > "$D/xl/worksheets/donnees.xml"
zipdir "$D" no-header-row.xlsx

# ---------- only-header.xlsx : feuille sans données ----------
D="$WORK/onlyhdr"; skeleton "$D"
printf '%s\n' "$SHARED_STRINGS" > "$D/xl/sharedStrings.xml"
{ echo "<?xml version=\"1.0\"?><worksheet $NS><sheetData>"; hdr; echo '</sheetData></worksheet>'; } > "$D/xl/worksheets/donnees.xml"
zipdir "$D" only-header.xlsx

# ---------- malformed-sheet.xlsx : XML tronqué ----------
D="$WORK/malformed"; skeleton "$D"
printf '%s\n' "$SHARED_STRINGS" > "$D/xl/sharedStrings.xml"
{ echo "<?xml version=\"1.0\"?><worksheet $NS><sheetData>"; hdr; echo '<row r="2"><c r="C2" t="s"><v>4</v></c'; } > "$D/xl/worksheets/donnees.xml"
zipdir "$D" malformed-sheet.xlsx

# ---------- bad-ss-index.xlsx : index de texte partagé hors limites ----------
D="$WORK/badss"; skeleton "$D"
printf '%s\n' "$SHARED_STRINGS" > "$D/xl/sharedStrings.xml"
{ echo "<?xml version=\"1.0\"?><worksheet $NS><sheetData>"; hdr; echo "<row r=\"2\">$(s C2 999)</row></sheetData></worksheet>"; } > "$D/xl/worksheets/donnees.xml"
zipdir "$D" bad-ss-index.xlsx

# ---------- bad-cellref.xlsx : référence de colonne démesurée ----------
D="$WORK/badref"; skeleton "$D"
printf '%s\n' "$SHARED_STRINGS" > "$D/xl/sharedStrings.xml"
{ echo "<?xml version=\"1.0\"?><worksheet $NS><sheetData>"; hdr; echo "<row r=\"2\"><c r=\"ZZZZZZZZZZZZZZZZZZZZ2\"><v>1</v></c></row></sheetData></worksheet>"; } > "$D/xl/worksheets/donnees.xml"
zipdir "$D" bad-cellref.xlsx

# ---------- weird-values.xlsx : sans sharedStrings, nombres hostiles, cellules sans r ----------
D="$WORK/weird"; skeleton "$D"
sed -i '' '/sharedStrings/s#<Relationship Id="rId4"[^>]*/>##' "$D/xl/_rels/workbook.xml.rels"
{
    echo "<?xml version=\"1.0\"?><worksheet $NS><sheetData>"
    echo "<row r=\"1\">$(is C1 TYPE)$(is I1 ' nom appelé ')$(is J1 ' sda ')$(is K1 ' description ')$(is X1 tag)$(is Y1 NOTE)</row>"
    echo "<row r=\"2\">$(is C2 entrant)$(n J2 1e400)</row>"
    echo "<row r=\"3\">$(is C3 entrant)$(n J3 NaN)</row>"
    echo "<row r=\"4\">$(is C4 entrant)$(n J4 99999999999999999999)</row>"
    # Cellules sans attribut r : positions A, B, C… déduites de l'ordre.
    echo '<row><c t="inlineStr"><is><t>a</t></is></c><c t="inlineStr"><is><t>b</t></is></c><c t="inlineStr"><is><t>sortant</t></is></c></row>'
    echo '</sheetData></worksheet>'
} > "$D/xl/worksheets/donnees.xml"
zipdir "$D" weird-values.xlsx

# ---------- fichiers qui ne sont pas des xlsx ----------
printf 'Ceci est un texte, pas un classeur.\n' > "$OUT/not-zip.xlsx"
: > "$OUT/empty.xlsx"
printf '\xd0\xcf\x11\xe0\xa1\xb1\x1a\xe1' > "$OUT/ole.xlsx"
SIZE=$(stat -f %z "$OUT/main.xlsx")
head -c $((SIZE / 2)) "$OUT/main.xlsx" > "$OUT/truncated.xlsx"
mkdir -p "$WORK/nowb" && echo bonjour > "$WORK/nowb/a.txt" && (cd "$WORK/nowb" && zip -q -X "$OUT/no-workbook.xlsx" a.txt)

# ---------- faux unzip pour la carte des points de défaillance ----------
printf '#!/bin/sh\nexec /bin/sleep 30\n' > "$OUT/unzip-hang.sh"
printf '#!/bin/sh\nexit 0\n' > "$OUT/unzip-silent.sh"
printf '#!/bin/sh\necho "erreur simulee" >&2\nexit 3\n' > "$OUT/unzip-fail.sh"
chmod +x "$OUT"/unzip-*.sh

# ---------- no-permission.xlsx : fichier sans droit de lecture ----------
cp "$OUT/main.xlsx" "$OUT/no-permission.xlsx" && chmod 000 "$OUT/no-permission.xlsx"

ls "$OUT"
