import AppKit
import os
import Security
import Sparkle

// CARTE DES POINTS DE DÉFAILLANCE (écrite avant le code ; chaque point a une réponse).
// Appels externes : Sparkle 2 (téléchargement HTTPS du flux appcast.xml puis de l'archive .zip,
// vérification EdDSA, remplacement de l'application par l'outil Autoupdate, relance).
// Règle : une vérification qui échoue n'empêche ni ne perturbe jamais le comptage (Sparkle travaille
// en asynchrone, hors du fil d'analyse, et aucune fenêtre modale n'est ouverte au lancement) ;
// une vérification demandée à la main n'échoue jamais en silence.
//
// | Point                                   | Effet                                              | Ce que voit l'utilisateur                                   |
// |-----------------------------------------|----------------------------------------------------|-------------------------------------------------------------|
// | Flux injoignable (hors ligne, DNS, 404, | vérification abandonnée, rien n'est téléchargé ;   | auto : rien (journal) ; à la main : alerte d'erreur de       |
// |  GitHub indisponible, délai dépassé)    | nouvel essai au cycle suivant (24 h)               | Sparkle (« erreur… mise à jour »), le comptage continue      |
// | Flux invalide (XML mal formé, version   | idem ; un élément incompatible (macOS, arm64) est  | auto : rien (journal) ; à la main : alerte d'erreur, ou      |
// |  illisible, élément incompatible)       | ignoré                                             | « vous avez la dernière version » si aucun élément valable  |
// | Signature EdDSA invalide ou absente     | archive rejetée AVANT extraction                   | auto : rien (journal) ; installation demandée : alerte      |
// |                                         | (SUVerifyUpdateBeforeExtraction), puis supprimée ; | d'erreur de Sparkle ; l'application reste dans sa version   |
// |                                         | l'application en place n'est pas touchée           |                                                             |
// | Téléchargement interrompu (réseau,      | fichier partiel supprimé, application intacte      | auto : rien (journal), nouvel essai au cycle suivant ;      |
// |  disque plein)                          |                                                    | à la main : alerte « échec du téléchargement »              |
// | Emplacement non modifiable : transloquée| aucune vérification lancée (ni réseau ni           | auto : rien (journal) ; à la main : alerte en français      |
// |  (Gatekeeper), volume en lecture seule, | téléchargement) : contrôle fait avant Sparkle et   | expliquant de déplacer l'application (~/Applications sans   |
// |  dossier non modifiable (sans admin)    | dans updater(_:mayPerform:)                        | droits admin), voir UpdateLocation.message                  |
// | Annulation par l'utilisateur (Annuler,  | session arrêtée, fichiers temporaires supprimés,   | la fenêtre de Sparkle se ferme ; rien d'autre               |
// |  Plus tard, Ignorer cette version)      | application intacte                                |                                                             |
// | Installation qui échoue (droits retirés,| l'ancienne version reste en place (remplacement    | alerte d'erreur de Sparkle si l'installation était demandée ;|
// |  disque plein pendant le remplacement)  | par déplacement, annulé en cas d'échec)            | l'application continue de s'ouvrir dans l'ancienne version  |
// | Relance qui échoue après installation   | la nouvelle version est installée mais pas rouverte| l'application ne se rouvre pas : l'ouvrir à la main ; la    |
// |                                         |                                                    | version est visible dans « À propos de Journal d’appels »   |
// | Sparkle.framework absent ou illisible   | lié FAIBLEMENT (build.sh) : dyld ne le charge pas  | rien au lancement ; à la main : alerte en français (module  |
// |  (supprimé, binaire remplacé)           | et l'app démarre quand même ; sparkleLoaded faux : | absent ou abîmé, comptage non concerné, lien de             |
// |                                         | aucun symbole de Sparkle touché. Prouvé : fenêtre  | téléchargement manuel)                                      |
// |                                         | et --cli comptent (test « sans Sparkle »)          |                                                             |
// | Sparkle chargé mais page de code        | signature statique vérifiée (SecStaticCode, code   | rien au lancement ; à la main : même alerte (module abîmé)  |
// |  altérée (signature invalide)           | imbriqué compris) AVANT tout appel à Sparkle : pas |                                                             |
// |                                         | de contrôleur, aucun code de Sparkle exécuté.      |                                                             |
// |                                         | Prouvé : pages profondes altérées -> la fenêtre    |                                                             |
// |                                         | reste ouverte, --cli compte                        |                                                             |
// | Page altérée lue dès le chargement      | CAS RESTANT : macOS tue le processus (SIGKILL)     | l'application ne s'ouvre pas, --cli non plus : la           |
// |  (début de __text de Sparkle)           | avant main ; aucun code de l'app ne peut l'éviter  | réinstaller (archive de la page Releases)                   |
// | Sparkle ne démarre pas (configuration   | erreur de start() gardée ; aucune vérification     | rien au lancement ; à la main : alerte en français avec la  |
// |  invalide : flux, clé publique)         | automatique                                        | raison et le lien de téléchargement manuel                  |
// | Mode --cli ou auto-test                 | aucun objet Sparkle créé (UpdatePolicy) : aucun    | sans objet ; le menu dit que les mises à jour sont          |
// |  (JOURNAL_APPELS_SELFTEST*)             | accès réseau                                       | désactivées dans ce mode                                    |
// | « Installer et relancer » pendant un    | relance REPORTÉE jusqu'à la fin de l'analyse        | l'analyse se termine et s'affiche, puis l'application se    |
// |  comptage                               | (shouldPostponeRelaunch) ; l'analyse annulée la     | ferme et se rouvre dans la nouvelle version                 |
// |                                         | termine aussi                                      |                                                             |
// | Fermeture pendant un comptage (Quitter, | applicationWillTerminate annule l'analyse et       | rien : l'analyse est abandonnée, aucune copie du classeur   |
// |  installation à la fermeture)           | supprime les copies temporaires de ce processus    | ne reste dans le dossier temporaire                         |
// | Arrêt brutal pendant un comptage (kill, | la copie temporaire du classeur reste jusqu'au      | rien ; la copie (données personnelles) est supprimée au     |
// |  plantage, panne de courant)            | lancement suivant : TempCleanup.purge (pid mort)   | prochain lancement, fenêtre ou --cli                        |

final class UpdateManager: NSObject, SPUUpdaterDelegate, NSMenuItemValidation {
    static let manualDownloadURL = "https://github.com/tourneur-maxime/journal-appels/releases/latest"

    private let log = Logger(subsystem: "fr.mtourneur.journal-appels", category: "mises-a-jour")
    private let enabled: Bool
    private var controller: SPUStandardUpdaterController?
    private var started = false
    /// Sparkle chargé ET signature intacte (sinon aucun code de Sparkle n'est exécuté).
    private var available = false
    private var startError: Error?
    /// Une analyse est-elle en cours ? (fourni par AppDelegate) : la relance après installation attend sa fin.
    var isBusy: () -> Bool = { false }
    private var pendingRelaunch: (() -> Void)?

    init(arguments: [String] = CommandLine.arguments,
         environment: [String: String] = ProcessInfo.processInfo.environment) {
        enabled = UpdatePolicy.updatesAllowed(arguments: arguments, environment: environment)
        super.init()
        log.notice("Lancement de la version \(Self.appVersion, privacy: .public)")
        guard enabled else {
            log.notice("Mises à jour désactivées pour ce lancement (mode test)")
            return
        }
        // Sparkle est lié faiblement (build.sh) : s'il manque ou ne se charge pas, aucun symbole de Sparkle
        // n'est touché ; le comptage et --cli fonctionnent, la mise à jour est signalée indisponible.
        guard Self.sparkleLoaded else {
            log.error("Sparkle.framework absent ou non chargé : mises à jour indisponibles")
            return
        }
        // Une page de code altérée ferait tuer l'application par macOS dès que Sparkle l'exécuterait :
        // la signature du framework (et de ses outils) est vérifiée AVANT tout appel à Sparkle.
        let integrity = Self.sparkleSignatureStatus()
        guard integrity == errSecSuccess else {
            log.error("Sparkle.framework altéré (signature invalide, \(integrity)) : mises à jour indisponibles")
            return
        }
        available = true
        // Démarrage manuel : SPUStandardUpdaterController.startUpdater() ouvrirait une alerte modale en cas d'échec.
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
        if let problem = currentLocationProblem() {
            log.notice("Emplacement non modifiable (\(String(describing: problem), privacy: .public)) : aucune vérification automatique")
            return
        }
        startIfNeeded()
    }

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    /// Le framework a-t-il été chargé par dyld ? (seul test fait avant tout usage d'un symbole de Sparkle)
    static var sparkleLoaded: Bool {
        NSClassFromString("SPUStandardUpdaterController") != nil && NSClassFromString("SPUUpdater") != nil
    }

    /// Vérification statique de la signature de Contents/Frameworks/Sparkle.framework, code imbriqué compris
    /// (XPC, Autoupdate, Updater.app), sans exécuter de code de Sparkle.
    static func sparkleSignatureStatus() -> OSStatus {
        guard let url = Bundle.main.privateFrameworksURL?.appendingPathComponent("Sparkle.framework") else { return errSecCSUnsigned }
        var code: SecStaticCode?
        let created = SecStaticCodeCreateWithPath(url as CFURL, [], &code)
        guard created == errSecSuccess, let staticCode = code else { return created }
        let flags = SecCSFlags(rawValue: SecCSFlags.RawValue(kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode))
        return SecStaticCodeCheckValidity(staticCode, flags, nil)
    }

    static var sparkleVersion: String {
        guard sparkleLoaded else { return "indisponible" }
        return Bundle(for: SPUUpdater.self).object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    /// Fin d'une analyse : une relance reportée (installation demandée pendant l'analyse) a lieu maintenant.
    func analysisFinished() {
        guard let relaunch = pendingRelaunch else { return }
        pendingRelaunch = nil
        log.notice("Analyse terminée : installation et relance reprises")
        relaunch()
    }

    private func currentLocationProblem() -> UpdateLocationProblem? {
        UpdateLocation.problem(bundlePath: Bundle.main.bundlePath)
    }

    @discardableResult
    private func startIfNeeded() -> Bool {
        guard let c = controller else { return false }
        if started { return true }
        do {
            try c.updater.start()
            started = true
            startError = nil
            log.notice("Module de mise à jour démarré, flux : \(c.updater.feedURL?.absoluteString ?? "(aucun)", privacy: .public)")
        } catch {
            startError = error
            log.error("Démarrage du module de mise à jour impossible : \(error.localizedDescription, privacy: .public)")
        }
        return started
    }

    // MARK: Menu « Rechercher les mises à jour… »

    @objc func checkForUpdates(_ sender: Any?) {
        guard enabled else {
            alert("Mises à jour désactivées", "Les mises à jour sont désactivées pour ce lancement (mode d’auto-test).")
            return
        }
        guard available, let c = controller else {
            alert("Recherche de mises à jour impossible",
                  "Le module de mise à jour (Sparkle.framework) est absent ou abîmé dans l’application.\n\n"
                  + "Le comptage des appels n’est pas concerné. Retéléchargez la dernière version à la main : "
                  + Self.manualDownloadURL)
            return
        }
        if let problem = currentLocationProblem() {
            let m = UpdateLocation.message(for: problem)
            alert(m.title, m.detail)
            return
        }
        guard startIfNeeded() else {
            let reason = startError?.localizedDescription ?? "raison inconnue"
            alert("Recherche de mises à jour impossible",
                  "Le module de mise à jour n’a pas pu démarrer (\(reason)).\n\n"
                  + "Le comptage des appels n’est pas concerné. La dernière version peut être téléchargée à la main : "
                  + Self.manualDownloadURL)
            return
        }
        c.checkForUpdates(sender)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(checkForUpdates(_:)), started, let c = controller {
            return c.updater.canCheckForUpdates   // grisé pendant une vérification en cours
        }
        return true   // sinon cliquable : le clic explique pourquoi rien ne peut être vérifié
    }

    private func alert(_ title: String, _ detail: String) {
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = title
        a.informativeText = detail
        a.addButton(withTitle: "OK")
        a.runModal()
    }

    // MARK: SPUUpdaterDelegate (garde-fou d'emplacement et journal)

    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        guard let problem = currentLocationProblem() else { return }
        let m = UpdateLocation.message(for: problem)
        log.notice("Vérification refusée : emplacement non modifiable")
        throw NSError(domain: "fr.mtourneur.journal-appels.mises-a-jour", code: 1,
                      userInfo: [NSLocalizedDescriptionKey: m.title, NSLocalizedRecoverySuggestionErrorKey: m.detail])
    }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        log.notice("Mise à jour trouvée : \(item.displayVersionString, privacy: .public) (\(item.versionString, privacy: .public))")
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        log.notice("Aucune mise à jour plus récente")
    }

    func updater(_ updater: SPUUpdater, didDownloadUpdate item: SUAppcastItem) {
        log.notice("Mise à jour téléchargée : \(item.versionString, privacy: .public)")
    }

    func updater(_ updater: SPUUpdater, failedToDownloadUpdate item: SUAppcastItem, error: Error) {
        log.error("Échec du téléchargement : \(error.localizedDescription, privacy: .public)")
    }

    // Appelé quand l'outil d'installation a pris l'archive en charge, AVANT sa vérification EdDSA
    // (constaté à l'essai : une archive mal signée passe ici puis est rejetée).
    func updater(_ updater: SPUUpdater, didExtractUpdate item: SUAppcastItem) {
        log.notice("Archive \(item.versionString, privacy: .public) remise à l’outil d’installation (vérification EdDSA, extraction)")
    }

    func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
        log.notice("Installation de la mise à jour : \(item.versionString, privacy: .public)")
    }

    // « Installer et relancer » pendant une analyse : la fermeture attend la fin de l'analyse (ou son annulation).
    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                 untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        guard isBusy() else { return false }
        pendingRelaunch = installHandler
        log.notice("Installation de \(item.versionString, privacy: .public) reportée à la fin de l’analyse en cours")
        return true
    }

    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        // Appelé seulement après la vérification de la signature EdDSA de l'archive.
        log.notice("Mise à jour \(item.versionString, privacy: .public) vérifiée et prête : installée à la fermeture")
        return false
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        let e = error as NSError
        if e.domain == SUSparkleErrorDomain && e.code == Int(SUError.noUpdateError.rawValue) { return }   // « à jour » : pas une erreur
        log.error("Mise à jour abandonnée : \(error.localizedDescription, privacy: .public)")
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        if let error = error as NSError?, !(error.domain == SUSparkleErrorDomain && error.code == Int(SUError.noUpdateError.rawValue)) {
            log.notice("Cycle de mise à jour terminé avec erreur : \(error.localizedDescription, privacy: .public)")
        }
    }
}
