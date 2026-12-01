# Journal d’appels — appels par SDA

Petite application macOS native : on lui donne un export Excel (.xlsx) du journal d’appels, elle affiche le nombre d’appels par numéro SDA.

## Usage

- **Fenêtre** : double-cliquer `build/JournalAppels.app`, puis glisser-déposer un .xlsx dans la fenêtre. On peut aussi utiliser le bouton « Ouvrir… » (⌘O) ou déposer le fichier sur l’icône du Dock. La fenêtre affiche :
  - le tableau SDA | Nom | Entrants | Sortants | Total, avec la ligne de total ;
  - la liste à part « Erreurs de ligne » ;
  - le bandeau d’avertissements (ou la ligne « Structure du fichier conforme (30 colonnes). ») ;
  - un bouton « Exporter en CSV… » (⌘E).
- **Texte (vérification)** : `build/JournalAppels.app/Contents/MacOS/JournalAppels --cli <fichier.xlsx> [--csv <sortie.csv>]`. Le résultat s’écrit sur la sortie standard, sans fenêtre. Codes de sortie : 0 = succès, 1 = erreur (message en français sur stderr), 2 = usage.

- **Auto-test de la fenêtre** : `open -n --env JOURNAL_APPELS_SELFTEST=/tmp/etat.txt --env JOURNAL_APPELS_SELFTEST_QUIT=1 -a build/JournalAppels.app <fichier.xlsx>`. L’état affiché (statut, bandeau, tableaux, en-têtes de colonnes, menus) est écrit dans `/tmp/etat.txt`, puis l’application se ferme. Variables complémentaires :
  - `--env JOURNAL_APPELS_SELFTEST_PNG=/tmp/fenetre.png` : le contenu de la fenêtre est aussi rendu en image, dans son apparence réelle ;
  - `--env JOURNAL_APPELS_SELFTEST_APPEARANCE=light` (ou `dark`) : apparence claire ou sombre imposée à la fenêtre dès sa création.

  Sans ces variables, rien ne change.

## Règles appliquées

1. Seules les colonnes C (Type), I (Nom Appelé), J (SDA), K (Description), X (Tag) et Y (Note) sont lues pour le calcul, repérées par leur lettre. La colonne AB (Call Id) sert au contrôle des doublons. La ligne 1 n’est jamais comptée. Voir « Contrôle de la structure ».
2. Les comparaisons se font après suppression des espaces en début et fin, sans tenir compte de la casse (et en unifiant la forme des accents). Le Type est comparé par égalité, le Tag par « contient ».
3. Si le Tag contient « Erreur de ligne » ou « Erreur ligne », la ligne est exclue du calcul, quel que soit son Type. Elle est reportée dans la liste à part avec son numéro de ligne Excel, sa SDA, son Tag et sa Note.
4. Sinon, la ligne est retirée si son Type vaut abandon, manqué ou répondeur, ou si son Tag contient NPF ou NFP.
5. Toutes les autres lignes sont comptées (entrant et sortant) et groupées par SDA. Le tableau est trié par Total décroissant, puis par SDA.
   - **Entrants** : lignes comptées de Type « entrant ». **Sortants** : lignes comptées de Type « sortant ». **Total** : toutes les lignes comptées de la SDA.
   - Une ligne comptée d’un autre Type entre dans Total, mais ni dans Entrants ni dans Sortants. L’avertissement qui la signale le précise.
   - La ligne de total donne les trois sommes ; dans la fenêtre : « Total : N appels comptés (E entrants, S sortants) ».
6. Une SDA stockée comme nombre à 9 chiffres retrouve son zéro initial.
7. **SDA vide** (J vide ou faite d’espaces) : la ligne est affichée « SDA vide - <Description> », où la Description est le contenu de la colonne K, sans les espaces de début et de fin. Si K est vide aussi, elle est affichée « SDA vide ».
   - Les lignes à SDA vide sont donc regroupées par Description : deux Descriptions différentes donnent deux lignes du tableau.
   - Le même libellé sert dans la liste « Erreurs de ligne », dans la fenêtre, en mode `--cli` et dans le CSV.
   - Les règles de filtrage, le tri et le total ne changent pas.
8. **Nom du praticien** : une colonne « Nom » s’affiche entre SDA et Entrants, dans le tableau, dans la liste « Erreurs de ligne », en mode `--cli` et dans le CSV.
   - Le nom d’une SDA est le libellé de la colonne I (sans espaces de bord) le plus fréquent parmi toutes les lignes non sortantes de cette SDA, y compris les lignes retirées et les lignes en erreur. Sur les sortants, la colonne I contient le numéro composé : ces lignes sont ignorées.
   - Les valeurs vides et celles qui ressemblent à un numéro (chiffres, espaces, `+`, points, tirets, parenthèses) sont ignorées. En cas d’égalité, l’ordre alphabétique départage.
   - Si une SDA a plusieurs libellés, le plus fréquent est affiché et un avertissement nomme la SDA et le nombre de libellés.
   - Sans libellé trouvé, la fenêtre et `--cli` affichent « (nom inconnu) » et le CSV laisse la cellule vide. Les lignes « SDA vide - … » n’ont pas de nom.
   - Le comptage, le tri et le total ne changent pas.

Une ligne entièrement vide est ignorée (avertissement).

## Contrôle de la structure

Ces chiffres servent à une facturation : un export dont la structure a changé ne doit jamais produire un tableau faux en silence. La référence est l’export actuel : 30 colonnes, de A (Date) à AD (Code Affaire). La liste complète est dans `Sources/Core/Structure.swift`.

**Bloquant**. Aucun tableau n’est affiché et l’export CSV est désactivé ; en `--cli`, le code de sortie vaut 1.
- **B1** : une colonne nécessaire (C Type, I Nom Appelé, J SDA, K Description, X Tag, Y Note) n’a pas l’intitulé attendu à sa place (comparaison sans espaces de bord ni casse). Le message nomme chaque colonne fautive et ce qu’elle contient. Si l’intitulé attendu existe ailleurs dans la ligne 1, il donne sa nouvelle lettre (« la colonne « SDA » est attendue en J, trouvée en K »). Les données ne sont jamais relues à un autre emplacement.
- Une ligne 1 absente ou vide est aussi bloquante. Si une ligne suivante (2 à 20) porte les intitulés attendus, le message indique que les en-têtes semblent s’y trouver. Si la première feuille est vide et qu’une autre feuille contient des données, le message nomme cette feuille.

**Avertissements**. Le tableau s’affiche, sous un bandeau orange qui donne le nombre exact d’avertissements. Au-delà d’environ 9 lignes, le texte défile : l’ascenseur reste affiché et le titre ajoute « faites défiler pour tout lire ». Ordre, du plus grave au moins grave pour les chiffres : A6, A3, A4, A5, A8, libellés concurrents, A1, A2, A7, puis le reste. Cet ordre est le même dans la fenêtre, en `--cli` et dans le CSV.
- **A1** : l’en-tête n’a pas 30 colonnes. Le message donne le nombre trouvé et les intitulés en plus ou en moins, avec leurs lettres. Un intitulé de la référence présent plus de fois qu’attendu est nommé avec toutes ses lettres (« « Date » × 2 (A, AE) au lieu de 1 »).
- **A2** : une colonne non utilisée pour le calcul a changé d’intitulé ou de place. Le message ne dit « sans effet sur les chiffres » que si la colonne AB (Call Id) n’est pas en cause.
- **A3** : Type inconnu (ni entrant, sortant, répondeur, manqué, abandon), Type vide compris. Chaque valeur est donnée avec son effectif et son traitement : comptée dans Total seulement, retirée par tag ou mise à part.
- **A4** : Tag dont la valeur n’est pas exactement (sans espaces de bord ni casse) NPF, NFP, « Erreur de ligne » ou « Erreur ligne ». Exemples : « Confirmé (pas NPF) », « Erreur ligne corrigée ». Le traitement « contient » ne change pas ; le message donne, pour chaque valeur, l’effectif et le traitement réellement appliqué (mise à part, retirée car contient NPF/NFP, retirée par son Type, comptée normalement).
- **A5** : SDA non vide qui n’est pas faite de 10 chiffres commençant par 0 (après la remise du zéro initial).
- **A6** : identifiant d’appel (AB « Call Id ») en double. Le message donne le nombre de lignes en trop et leurs numéros. Rien n’est dédoublonné. Si AB ne porte pas l’intitulé « Call Id », un avertissement dit que les doublons ne sont pas contrôlés.
- **A7** : classeur à plusieurs feuilles. Seule la première est lue, et son nom est donné.
- **A8** : ligne sans Type ni SDA mais avec d’autres cellules remplies (ligne de total ou de commentaire glissée dans l’export). Le message donne le nombre et les 10 premiers numéros de ligne.

Quand aucun de ces contrôles ne signale rien, la fenêtre, `--cli` et le CSV affichent « Structure du fichier conforme (30 colonnes). ». Les autres avertissements restent, par exemple les libellés concurrents pour une SDA, le zéro initial remis ou les lignes vides.

## Export CSV

- Séparateur point-virgule, encodage UTF-8 avec BOM, fins de ligne CRLF.
- Contenu : le tableau, le total, la liste des erreurs de ligne et la section « Avertissements ». Celle-ci contient tous les avertissements, contrôles de structure compris, dans le même ordre que la fenêtre ; s’il n’y a rien à signaler, elle contient « Structure du fichier conforme (30 colonnes). ». Un CSV transmis seul montre ainsi les doutes.
- **Zéro initial** : une SDA composée uniquement de chiffres est écrite `="0123456789"`, sinon Excel supprimerait le zéro à l’ouverture.
- **SDA vide** : le libellé « SDA vide - … » est écrit en texte, sans `="…"`.
- **Formules** : un texte venu du fichier (Nom, Tag, Note, Description d’une SDA vide) qui commence par `=`, `+`, `-` ou `@` est précédé d’une apostrophe, pour qu’Excel ne l’exécute pas comme une formule.

## Reconstruire

Il suffit des Command Line Tools. Ni Xcode ni dépendance réseau ne sont nécessaires.

```
./build.sh          # compile (swiftc), dessine l’icône, assemble build/JournalAppels.app, signe ad hoc (codesign -s -), crée l’archive
./build.sh test     # idem, avec les tests automatisés (.xlsx synthétiques de Tests/make-fixtures.sh) avant l’archive
```

## Organisation

- `Sources/Core/` : le cœur, sans interface.
  - `ZipReader` : `/usr/bin/unzip -p`, avec délai, plafond de taille et annulation.
  - `XLSXReader` : workbook, rels, sharedStrings, inlineStr, texte enrichi.
  - `CallCounter` : les règles.
  - `Structure` : l’en-tête de référence et les contrôles de structure.
  - `Report` : sortie texte et CSV.
- `Sources/App/` : l’interface AppKit et le mode `--cli`.
- `Sources/Logo/Logo.swift` : le logo (combiné téléphonique et barres de comptage), dessiné par code avec CoreGraphics. Le même dessin sert à l’icône et à la fenêtre.
- `build/JournalAppels.zip` : l’archive à envoyer.
  - Elle est supprimée au début de chaque construction et recréée seulement si la construction réussit (et, avec `test`, si les tests sont verts).
  - Elle ne contient pas d’entrées `._*` (`ditto --norsrc --noextattr`).
  - Elle est vérifiée après extraction par `ditto` et par `unzip` (`codesign --verify --deep --strict`).
  - En cas d’échec ou d’interruption avant la fin de la vérification (création du dossier temporaire comprise), l’archive est supprimée : elle n’existe que marquée vérifiée.
- `Tools/make-icon/` : le générateur des PNG de l’icône. `build.sh` l’appelle, puis `iconutil` produit `AppIcon.icns`. Un aperçu 512 px est écrit dans `build/AppIcon-512.png`.
- `Tests/` : le générateur de classeurs synthétiques et le jeu de tests.

## Points de défaillance

La carte détaillée est en tête de `Sources/Core/ZipReader.swift`. Chaque cas affiche un message en français dans la fenêtre, sans plantage :

- fichier absent, illisible ou refusé par le système ;
- fichier qui n’est pas un xlsx ;
- ancien .xls ou classeur protégé ;
- unzip introuvable, en échec, muet ou bloqué (délai de 60 s) ;
- archive démesurée ;
- XML invalide ;
- classeur sans feuille, ou feuille sans données ;
- annulation (bouton « Annuler », ou dépôt d’un autre fichier pendant l’analyse).

Le fichier est d’abord copié dans un dossier temporaire privé. Cette copie est supprimée à la fin de l’analyse.
