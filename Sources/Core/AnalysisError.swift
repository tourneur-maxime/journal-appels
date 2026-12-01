import Foundation

public enum AnalysisError: Error, Equatable, CustomStringConvertible {
    case fileUnreadable(String)
    case permission(String)
    case notXLSX
    case legacyOrEncrypted
    case unzipUnavailable
    case unzipTimeout
    case corruptArchive
    case missingPart(String)
    case emptyPart(String)
    case partTooLarge(String)
    case malformedXML(String)
    case noSheet
    case noData
    case structure(String)
    case cancelled

    /// Message en français destiné à l'utilisateur.
    public var description: String {
        switch self {
        case .fileUnreadable(let name):
            return "Impossible de lire le fichier « \(name) ». Vérifiez qu’il existe toujours et qu’il n’est pas ouvert ailleurs en écriture."
        case .permission(let name):
            return "Accès refusé au fichier « \(name) ». Autorisez l’application dans Réglages Système > Confidentialité et sécurité > Fichiers et dossiers, ou copiez le fichier ailleurs (Bureau, Documents) puis réessayez."
        case .notXLSX:
            return "Ce fichier n’est pas un classeur Excel .xlsx (contenu non reconnu). Enregistrez-le au format « Classeur Excel (.xlsx) » puis réessayez."
        case .legacyOrEncrypted:
            return "Ce fichier est un ancien classeur Excel (.xls) ou un classeur protégé par mot de passe. Ouvrez-le dans Excel, retirez la protection si besoin et enregistrez-le au format .xlsx."
        case .unzipUnavailable:
            return "L’outil système de décompression (/usr/bin/unzip) est introuvable ou ne peut pas être lancé."
        case .unzipTimeout:
            return "La décompression du fichier ne répond plus (délai dépassé). Le fichier est peut-être corrompu ou sur un disque réseau lent."
        case .corruptArchive:
            return "Le fichier .xlsx est endommagé ou incomplet (décompression impossible). Réenregistrez-le depuis Excel ou refaites l’export."
        case .missingPart(let part):
            return "Le classeur est incomplet : la partie interne « \(part) » est absente. Réenregistrez-le depuis Excel."
        case .emptyPart(let part):
            return "Le classeur est incomplet : la partie interne « \(part) » est vide."
        case .partTooLarge(let part):
            return "Le classeur est anormalement volumineux une fois décompressé (« \(part) »). Lecture interrompue par sécurité."
        case .malformedXML(let detail):
            return "Le contenu du classeur est illisible (XML invalide : \(detail)). Réenregistrez-le depuis Excel."
        case .noSheet:
            return "Le classeur ne contient aucune feuille lisible."
        case .noData:
            return "La première feuille ne contient aucune ligne de données (rien après la ligne d’en-tête)."
        case .structure(let message):
            return message
        case .cancelled:
            return "Analyse annulée."
        }
    }
}
