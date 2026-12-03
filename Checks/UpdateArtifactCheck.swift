import Foundation
import CryptoKit

private struct UpdateCheckError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum UpdateArtifact {
    static func verify(feed: Data, archive: Data, filename: String, version: String, publicKey: Data) throws {
        let document = try XMLDocument(data: feed, options: [.nodeLoadExternalEntitiesNever])
        guard let enclosure = try document.nodes(forXPath: "//item/enclosure").first as? XMLElement,
              let item = enclosure.parent,
              let url = enclosure.attribute(forName: "url")?.stringValue,
              url == "https://github.com/3xecutablefile/ghostbar-superbuffed/releases/download/v\(version)/\(filename)",
              let length = enclosure.attribute(forName: "length")?.stringValue, Int(length) == archive.count,
              let encodedSignature = enclosure.attribute(forName: "sparkle:edSignature")?.stringValue,
              let signature = Data(base64Encoded: encodedSignature),
              try item.nodes(forXPath: "./*[local-name()='version']").first?.stringValue == version else {
            throw UpdateCheckError("Update metadata does not match the release archive")
        }
        let key = try Curve25519.Signing.PublicKey(rawRepresentation: publicKey)
        guard key.isValidSignature(signature, for: archive) else {
            throw UpdateCheckError("The update archive signature is invalid")
        }
    }
}

@main
struct UpdateArtifactCheck {
    static func main() throws {
        if CommandLine.arguments.count == 5 {
            let feed = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
            let file = URL(fileURLWithPath: CommandLine.arguments[2])
            let encodedKey = try String(contentsOfFile: CommandLine.arguments[4], encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let key = Data(base64Encoded: encodedKey) else { throw UpdateCheckError("Invalid public key") }
            try UpdateArtifact.verify(feed: feed, archive: Data(contentsOf: file), filename: file.lastPathComponent,
                                      version: CommandLine.arguments[3], publicKey: key)
            print("PASS: release URL, version, archive length and Ed25519 signature match")
            return
        }
        let key = Curve25519.Signing.PrivateKey()
        let archive = Data("fixture release bytes".utf8), name = "Fixture.dmg", version = "1.4.0"
        let signature = try key.signature(for: archive).base64EncodedString()
        let xml = """
        <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item>
        <sparkle:version>1.4.0</sparkle:version><enclosure url="https://github.com/3xecutablefile/ghostbar-superbuffed/releases/download/v1.4.0/Fixture.dmg" length="\(archive.count)" sparkle:edSignature="\(signature)"/>
        </item></channel></rss>
        """
        try UpdateArtifact.verify(feed: Data(xml.utf8), archive: archive, filename: name, version: version, publicKey: key.publicKey.rawRepresentation)
        for (feed, bytes, publicKey) in [
            (xml, Data(archive.map { $0 ^ 0x01 }), key.publicKey.rawRepresentation),
            (xml.replacingOccurrences(of: "https://github.com", with: "http://example.com"), archive, key.publicKey.rawRepresentation),
            (xml, archive, Curve25519.Signing.PrivateKey().publicKey.rawRepresentation),
            (xml.replacingOccurrences(of: "<sparkle:version>1.4.0", with: "<sparkle:version>1.3.0"), archive, key.publicKey.rawRepresentation)
        ] {
            do {
                try UpdateArtifact.verify(feed: Data(feed.utf8), archive: bytes, filename: name, version: version, publicKey: publicKey)
                throw UpdateCheckError("An invalid update was accepted")
            } catch let error as UpdateCheckError where error.errorDescription == "An invalid update was accepted" { throw error }
            catch {}
        }
        print("PASS: signed update accepted; tampered archive, foreign URL, wrong key and version rejected")
    }
}
