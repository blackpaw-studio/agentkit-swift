import Foundation

/// English for an error that carries no `.model` text of its own. Foundation translates `localizedDescription` once
/// the host app ships another language, so system errors are worded again here from their domain and code, as
/// Foundation words them in English.
enum EnglishErrorText {
    /// Underlying errors followed, at most.
    private static let maxDepth = 4
    private static let networkDomains: Set<String> = [NSURLErrorDomain, "kCFErrorDomainCFNetwork"]
    /// Domains whose `userInfo` description is the system's, in the device's language.
    private static let systemDomains = networkDomains.union([NSCocoaErrorDomain, NSPOSIXErrorDomain, NSOSStatusErrorDomain,
                                                             NSMachErrorDomain])

    static func describe(_ error: any Error) -> String {
        // Its own words: a `LocalizedError`'s description is written by its author, not by Foundation.
        if let own = ownWords(error) { return own }
        let chain = sequence(first: error as NSError) { $0.userInfo[NSUnderlyingErrorKey] as? NSError }
            .prefix(maxDepth)
            .map { ownWords($0) ?? systemWords($0) }
        let causes = chain.dropFirst().reduce(into: [String]()) { kept, text in
            if text != chain[0], !kept.contains(text) { kept.append(text) }
        }
        return causes.isEmpty ? chain[0] : "\(chain[0]) (\(causes.joined(separator: "; ")))"
    }

    private static func ownWords(_ error: any Error) -> String? {
        if let described = error as? any AudienceDescribing { return described.description(for: .model) }
        return (error as? any LocalizedError)?.errorDescription
    }

    private static func systemWords(_ error: NSError) -> String {
        let known: String? = switch error.domain {
        case let domain where networkDomains.contains(domain): network(error.code)
        case NSCocoaErrorDomain: file(error)
        case NSPOSIXErrorDomain: posix(error.code)
        default: nil
        }
        // A description another library set is its author's text.
        let authored = systemDomains.contains(error.domain) ? nil : error.userInfo[NSLocalizedDescriptionKey] as? String
        return known ?? authored ?? "\(error.domain) error \(error.code)"
    }

    private static func posix(_ code: Int) -> String? {
        guard code > 0, code < Int(ELAST) else { return nil }
        return String(cString: strerror(Int32(code)))
    }

    private static func network(_ code: Int) -> String? {
        switch code {
        case NSURLErrorCancelled: "cancelled"
        case NSURLErrorBadURL: "bad URL"
        case NSURLErrorTimedOut: "The request timed out."
        case NSURLErrorUnsupportedURL: "unsupported URL"
        case NSURLErrorCannotFindHost: "A server with the specified hostname could not be found."
        case NSURLErrorCannotConnectToHost: "Could not connect to the server."
        case NSURLErrorNetworkConnectionLost: "The network connection was lost."
        case NSURLErrorDNSLookupFailed: "DNS lookup error"
        case NSURLErrorNotConnectedToInternet: "The Internet connection appears to be offline."
        case NSURLErrorSecureConnectionFailed: "A TLS error caused the secure connection to fail."
        case NSURLErrorServerCertificateHasBadDate: "The certificate for this server has expired."
        case NSURLErrorServerCertificateUntrusted: "The certificate for this server is invalid."
        case NSURLErrorServerCertificateHasUnknownRoot:
            "The certificate for this server was signed by an unknown certifying authority."
        case NSURLErrorServerCertificateNotYetValid: "The certificate for this server is not yet valid."
        case NSURLErrorClientCertificateRejected: "The server did not accept the certificate."
        case NSURLErrorClientCertificateRequired: "The server requires a client certificate."
        default: nil
        }
    }

    private static func file(_ error: NSError) -> String? {
        let path = error.userInfo[NSFilePathErrorKey] as? String ?? (error.userInfo[NSURLErrorKey] as? URL)?.path
        let url = path.map { URL(fileURLWithPath: $0) }
        let name = url?.lastPathComponent
        let folder = url?.deletingLastPathComponent().lastPathComponent
        /// "The file “x” …" when the error names one, "The file …" when it doesn't.
        func the(_ rest: String) -> String { name.map { "The file “\($0)” \(rest)" } ?? "The file \(rest)" }
        func saving(_ why: String) -> String {
            guard let name, let folder else { return "The file couldn’t be saved\(why)." }
            return "The file “\(name)” couldn’t be saved in the folder “\(folder)”\(why)."
        }
        switch error.code {
        case NSFileNoSuchFileError: return the("doesn’t exist.")
        case NSFileReadUnknownError: return the("couldn’t be opened.")
        case NSFileReadNoPermissionError: return the("couldn’t be opened because you don’t have permission to view it.")
        case NSFileReadCorruptFileError: return the("couldn’t be opened because it isn’t in the correct format.")
        case NSFileReadNoSuchFileError:
            return the("couldn’t be opened because \(name == nil ? "it doesn’t exist" : "there is no such file").")
        case NSFileReadTooLargeError: return the("couldn’t be opened because it is too large.")
        case NSFileWriteUnknownError: return saving("")
        case NSFileWriteNoPermissionError: return saving(" because you don’t have permission")
        case NSFileWriteFileExistsError: return saving(" because a file with the same name already exists")
        case NSFileWriteOutOfSpaceError: return saving(" because there isn’t enough space")
        case NSFileWriteVolumeReadOnlyError: return saving(" because the volume is read only")
        case NSFileReadInvalidFileNameError, NSFileWriteInvalidFileNameError:
            return name.map { "The file name “\($0)” is invalid." } ?? "The file name is invalid."
        case NSUserCancelledError: return "The operation was cancelled."
        case NSPropertyListReadCorruptError, NSCoderReadCorruptError:
            return "The data couldn’t be read because it isn’t in the correct format."
        case NSCoderValueNotFoundError: return "The data couldn’t be read because it is missing."
        default: return nil
        }
    }
}
