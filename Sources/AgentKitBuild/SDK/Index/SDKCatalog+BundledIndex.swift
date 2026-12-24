import Foundation

extension SDKCatalog {
    /// The index file this package ships for `pin`, ready for `FileIndexSource`. Nil for any other pin, including one
    /// with a cataloged name but another hash: a host with its own catalog supplies its own index files.
    /// For a shipped pin it traps, rather than return nil, if the app lacks the package's resource bundle.
    public static func bundledIndexURL(for pin: Pin) -> URL? {
        guard iphoneos.contains(pin) || pin == testing else { return nil }
        return Bundle.module.url(forResource: pin.resourceName, withExtension: "json", subdirectory: "SDKIndex")
    }
}
