import Foundation

/// A preserved provenance record for an authorized local import.
struct ArchiveSourceCredit: Codable, Sendable {
    let details: URL
    let license: URL
    let album: String
}
