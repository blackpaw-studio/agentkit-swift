import Foundation
import Testing
@testable import AgentKitBuild

/// The index files the package ships. A version bump changes the pins and the files, not these tests.
extension SDKIndexTests {
    /// Whatever version is pinned: its bundled index hashes to the pin and validates. An installed SDK is accepted only
    /// while its recorded index hash equals the pin, so the files must stay byte-identical.
    @Test func theCommittedIndexMatchesItsPinAndValidates() async throws {
        for pin in SDKCatalog.iphoneos + [SDKCatalog.testing] {
            let url = try #require(SDKCatalog.bundledIndexURL(for: pin), "no bundled index for \(pin.resourceName)")
            #expect(sha256Hex(try Data(contentsOf: url)) == pin.indexSHA256, "\(pin.resourceName)")
            let index = try await SDKIndexLoader(bundled: FileIndexSource(url: url), remote: nil, pin: pin).load()
            #expect(index.sdkVersion == pin.sdkVersion)
            #expect(index.files.count == index.totals.files)
            #expect(!index.files.isEmpty && !index.runs.isEmpty)
        }
    }

    /// A host's own pin must not be handed one of the package's files, which its loader would then refuse.
    @Test func thereIsNoBundledIndexForAPinThePackageDoesNotShip() throws {
        let shipped = try #require(SDKCatalog.iphoneos.first)
        let otherBytes = SDKCatalog.Pin(sdkName: shipped.sdkName, sdkVersion: shipped.sdkVersion,
                                        indexSHA256: String(repeating: "0", count: 64), resourceName: shipped.resourceName)
        let otherVersion = SDKCatalog.Pin(sdkName: "iphoneos", sdkVersion: "99.0",
                                          indexSHA256: shipped.indexSHA256, resourceName: "iphoneos-99.0")
        #expect(SDKCatalog.bundledIndexURL(for: otherBytes) == nil)
        #expect(SDKCatalog.bundledIndexURL(for: otherVersion) == nil)
    }
}
