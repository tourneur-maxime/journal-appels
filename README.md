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

## Installation sur un autre Mac

1. Télécharger `JournalAppels.zip` (page Releases du dépôt `tourneur-maxime/journal-appels`) et le dézipper (double-clic).
2. **Avant le premier lancement**, déplacer `JournalAppels.app` avec le Finder dans le dossier **Applications de votre compte** (`~/Applications` : dossier « Applications » dans votre dossier personnel, à créer s’il n’existe pas), ou dans le dossier Applications du Mac si vous en avez le droit. Sans droits administrateur, choisir `~/Applications` : l’application doit pouvoir se remplacer elle-même lors des mises à jour.
3. Premier lancement : l’application est signée ad hoc et non notarisée (aucune licence développeur Apple), donc macOS la bloque au premier double-clic.
   - Double-cliquer l’application, fermer l’alerte (« OK » ou « Terminé », **pas** « Placer dans la corbeille ») ;
   - ouvrir Réglages Système › Confidentialité et sécurité, descendre jusqu’au message sur Journal d’appels et cliquer **« Ouvrir quand même »**, puis confirmer « Ouvrir » (procédure décrite par Apple dans l’article « Open a Mac app from an unknown developer », support.apple.com/102445) ;
   - macOS peut demander un mot de passe à cette étape ; nous n’avons pas vérifié s’il exige celui d’un administrateur. Si c’est le cas sur un Mac sans droits administrateur, ou si ce réglage est géré par le service informatique, une alternative qui ne demande aucun droit administrateur est, dans Terminal : `xattr -dr com.apple.quarantine ~/Applications/JournalAppels.app`.
   - L’exception est mémorisée : les lancements suivants se font par simple double-clic.

## Mises à jour

- L’application intègre [Sparkle 2](https://sparkle-project.org) (licence MIT, texte dans `LICENSES/Sparkle.txt`, aussi copié dans l’application).
- Elle consulte une fois par jour le flux `appcast.xml` de la branche `main` du dépôt public (`https://raw.githubusercontent.com/tourneur-maxime/journal-appels/main/appcast.xml`). Menu **Journal d’appels › Rechercher les mises à jour…** pour vérifier tout de suite. La version installée est affichée dans **Journal d’appels › À propos de Journal d’appels**.
- Quand une version plus récente existe, Sparkle propose de l’installer ; l’archive téléchargée doit porter une signature EdDSA valide pour la clé publique inscrite dans l’application (`SUPublicEDKey`), vérifiée avant toute extraction. Sinon elle est rejetée et l’application reste dans sa version.
- Une vérification qui échoue (hors ligne, flux injoignable ou invalide, signature fausse) ne gêne jamais le comptage : en arrière-plan elle est seulement journalisée ; demandée à la main, elle affiche un message.
- Si l’application est ouverte depuis un emplacement qu’elle ne peut pas modifier (copie temporaire de Gatekeeper, image disque, dossier protégé comme Applications sans droits administrateur), aucune vérification automatique n’est lancée et le menu explique en français de la déplacer, par exemple dans `~/Applications`.
- Le mode `--cli` et les auto-tests (`JOURNAL_APPELS_SELFTEST*`) ne démarrent jamais Sparkle ni aucun accès réseau.
- Sparkle est lié faiblement : si `Sparkle.framework` manque ou est illisible dans l’application, elle démarre et compte quand même (fenêtre et `--cli`). Sa signature est aussi vérifiée avant tout usage : un framework dont une page de code a été altérée n’est pas utilisé. Dans ces cas, seul le menu de mise à jour indique que le module est indisponible.
- Cas restant : si la page altérée est lue dès le chargement, macOS tue l’application avant qu’elle démarre, `--cli` compris. Il faut alors réinstaller l’application.
- « Installer et relancer » pendant une analyse : la fermeture attend la fin de l’analyse.
- La carte des points de défaillance de la mise à jour est en tête de `Sources/App/Updater.swift`.

## Publier une version

Toutes les commandes se lancent depuis la racine du dépôt (le dossier qui contient `build.sh`).

1. Mettre le nouveau numéro dans `VERSION` (source unique : il alimente `CFBundleShortVersionString` et `CFBundleVersion`), valider (commit).
2. `./release.sh <version> [--notes "texte"]` : refuse de tourner si l’arbre git n’est pas propre, si `VERSION` diffère, si la version existe déjà (étiquette, entrée de `appcast.xml`) ou si un fichier ressemblant à une clé privée (`cle-sparkle*`, `*.key`, `*.pem`, `*private*key*`, `*.seed`) se trouve dans le dépôt. Il lance `./build.sh test`, copie l’archive dans `build/release/<version>/`, la signe avec `sign_update` (clé du trousseau), vérifie la signature et la taille, et ajoute l’entrée à `appcast.xml` (URL `https://github.com/tourneur-maxime/journal-appels/releases/download/v<version>/JournalAppels.zip`). Rien n’est publié : relire `git diff appcast.xml`.
3. Pour publier : `git checkout -- appcast.xml`, puis `./release.sh <version> --publish`.

Avec ou sans `--publish`, `release.sh` refuse de tourner si l’adresse effective d’auteur ou de committeur ne finit pas par `@users.noreply.github.com`. Le contrôle couvre la configuration du dépôt, la configuration globale et les variables `GIT_AUTHOR_EMAIL` et `GIT_COMMITTER_EMAIL`. Ainsi, une adresse personnelle n’entre jamais dans un commit ou une étiquette publics.

**Contrôles faits par `--publish` avant toute écriture en ligne**
- `origin` doit être `https://github.com/tourneur-maxime/journal-appels` (avec ou sans `.git`) et rien d’autre, en lecture comme en envoi.
  - Le contrôle porte sur toutes les adresses de `origin`, `pushurl` comprise, après les réécritures `url.<x>.insteadOf` et `pushInsteadOf`. Aucune règle de réécriture ne doit viser cette adresse.
  - Les adresses SSH sont refusées : en SSH, l’hôte réellement contacté dépend de `core.sshCommand`, `GIT_SSH_COMMAND` ou `~/.ssh/config`. Pour passer en HTTPS : `git remote set-url origin https://github.com/tourneur-maxime/journal-appels.git`.
  - Les commandes git en ligne du script imposent le protocole HTTPS et contrôlent l’adresse, mais une configuration git du compte qui désactiverait exprès la vérification du certificat pour github.com n’est pas neutralisée. Les réglages et variables SSH y sont neutralisés, et les identifiants sont fournis par `gh` (`gh auth git-credential`) pour ces seules commandes, sans modifier aucune configuration.
  - Les envois se font vers l’adresse vérifiée, écrite en toutes lettres.
- Si la configuration git demande de signer les commits ou les étiquettes, un essai de signature est fait. En cas d’échec (par exemple « Couldn’t find key in agent? »), le script s’arrête avec un message clair : charger la clé (`ssh-add`), puis relancer.
- `gh` doit être connecté à github.com avec le compte `tourneur-maxime` ; toutes ses commandes visent explicitement l’hôte github.com (`GH_HOST` ne peut pas les rediriger).
- La release ne doit pas exister. Une erreur de `gh` (réseau, dépôt introuvable) arrête le script ; elle n’est jamais prise pour « release absente ».
- L’étiquette ne doit pas être en ligne. Une erreur de lecture arrête aussi le script.
- Un envoi à blanc de `main` doit passer : il vérifie l’authentification et que `main` en ligne n’a pas avancé.

**Étapes de publication, et reprise exacte si l’une échoue** (le script affiche aussi ces commandes)

Ne relancez ni `build.sh` ni `release.sh` pendant une reprise : l’archive publiée doit être celle de `build/release/<version>/`, dont la signature est dans `appcast.xml`. `<adresse>` est l’adresse de `origin` affichée par le script.

| Étape | Action | Si elle échoue |
|---|---|---|
| 1 | étiquette locale `v<version>` | rien n’est en ligne : `git checkout -- appcast.xml`, corriger, relancer `./release.sh <version> --publish` |
| 2 | envoi de l’étiquette | rien n’est en ligne (vérifier que `git ls-remote <adresse> refs/tags/v<version>` n’affiche rien) : `git tag -d v<version>`, `git checkout -- appcast.xml`, corriger, relancer ; si l’étiquette est pourtant en ligne, reprendre comme à l’étape 3 |
| 3 | `gh release create` avec l’archive signée | l’étiquette est en ligne et le flux n’annonce rien. `gh release view v<version> --repo github.com/tourneur-maxime/journal-appels`. Si la release est absente : `gh release create v<version> build/release/<version>/JournalAppels.zip --repo github.com/tourneur-maxime/journal-appels --verify-tag --title "Journal d’appels <version>" --notes "…"`. Si elle est incomplète : `gh release upload v<version> build/release/<version>/JournalAppels.zip --repo github.com/tourneur-maxime/journal-appels --clobber`. Puis `git add appcast.xml && git commit -m "Release v<version>" && git push <adresse> HEAD:refs/heads/main` |
| 4 | contrôle de la taille de l’archive en ligne | comme l’étape 3, avec `gh release upload … --clobber` |
| 5 | commit de `appcast.xml` | la release est en ligne et personne n’est encore mis à jour : corriger (par exemple `ssh-add`), puis `git add appcast.xml && git commit -m "Release v<version>"` et `git push <adresse> HEAD:refs/heads/main` |
| 6 | envoi de `main` (le flux annonce la version) | `git push <adresse> HEAD:refs/heads/main` ; s’il est refusé parce que `main` a avancé : `git pull --rebase <adresse> main`, puis le même `git push` |

**Accès au trousseau**
- Au premier `sign_update`, macOS demande l’autorisation d’utiliser la clé du trousseau : répondre « Toujours autoriser ».
- Accordée le 2026-12-01, cette autorisation tient après une reconstruction : `build.sh` ré-extrait le même binaire `sign_update`. Elle sera sans doute à redonner après un changement de version de Sparkle.

## Clé de signature des mises à jour

- La clé privée EdDSA est dans le trousseau de session du Mac qui publie (entrée créée par `generate_keys` de Sparkle). Elle n’est ni dans le dépôt ni dans GitHub. La clé publique correspondante est `SUPublicEDKey` dans `Resources/Info.plist` ; `build/sparkle/bin/generate_keys -p` l’affiche (après un `./build.sh`).
- **Sauvegarde**, toujours hors du dépôt : `build/sparkle/bin/generate_keys -x ~/cle-sparkle-journal-appels.txt`, ranger le contenu de ce fichier dans un gestionnaire de mots de passe, puis `rm ~/cle-sparkle-journal-appels.txt`. Restauration sur un autre Mac : recopier le contenu dans un fichier hors du dépôt, `generate_keys -f <ce fichier>`, puis supprimer le fichier. Par sécurité, `.gitignore` exclut `cle-sparkle*`, `*.key`, `*.pem`, `*private*key*` et `*.seed`, et `release.sh` refuse de tourner si un tel fichier est dans le dépôt.
- **Perte de la clé** : l’application étant signée ad hoc (sans certificat Apple), la signature EdDSA est la seule preuve d’origine acceptée par Sparkle. Sans la clé, plus aucune mise à jour ne peut être acceptée par les applications déjà installées : chaque utilisateur devra télécharger et réinstaller la nouvelle version à la main (avec une nouvelle clé publique).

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

Il suffit des Command Line Tools ; Xcode n’est pas nécessaire. La première construction télécharge une fois l’archive officielle de Sparkle (environ 16 Mo) dans `Vendor/` (ignoré par git) ; son SHA-256, épinglé dans `build.sh`, est vérifié avant toute extraction, à chaque construction (échec net s’il diffère).

```
./build.sh          # Sparkle vérifié, compile (swiftc), dessine l’icône, assemble build/JournalAppels.app,
                    # signe ad hoc (composants de Sparkle, framework, application), crée l’archive
./build.sh test     # idem, avec les tests automatisés (.xlsx synthétiques de Tests/make-fixtures.sh) avant l’archive
```

`./build.sh test` est le gate à passer avant chaque commit.

## Organisation

- `Sources/Core/` : le cœur, sans interface.
  - `ZipReader` : `/usr/bin/unzip -p`, avec délai, plafond de taille et annulation.
  - `XLSXReader` : workbook, rels, sharedStrings, inlineStr, texte enrichi.
  - `CallCounter` : les règles.
  - `Structure` : l’en-tête de référence et les contrôles de structure.
  - `Report` : sortie texte et CSV.
  - `UpdateSupport` : règles de mise à jour testables sans réseau (activation, emplacement modifiable, messages).
  - `TempCleanup` : nommage et purge des copies temporaires des classeurs.
- `Sources/App/` : l’interface AppKit et le mode `--cli` ; `Updater.swift` : Sparkle (menu, garde-fous, journal).
- `VERSION` : numéro de version, source unique.
- `appcast.xml` : flux des mises à jour, complété par `release.sh`.
- `release.sh` : préparation (et, avec `--publish`, publication) d’une version.
- `LICENSES/Sparkle.txt` : licence de Sparkle.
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

Le fichier est d’abord copié dans un dossier temporaire privé (`journal-appels-<pid>-<UUID>`). Cette copie est supprimée à la fin de l’analyse. Elle l’est aussi à la fermeture de l’application, même en pleine analyse. Si le processus est tué en pleine analyse, la copie est supprimée au lancement suivant (fenêtre ou `--cli`). Une copie de l’ancien format (`journal-appels-<UUID>`, versions antérieures à 1.1.0) n’est supprimée que si elle a plus d’une heure, pour ne pas gêner une ancienne version en pleine analyse. Voir `Sources/Core/TempCleanup.swift`.
