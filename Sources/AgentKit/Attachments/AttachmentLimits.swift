import Foundation

/// The caps on chat attachments. They have their own quota, apart from the project's asset limits.
public enum AttachmentLimits {
    public static let maxPerMessage = 4
    public static let fileBytes = AssetLimits.downloadBytes
    public static let projectBytes = 50 << 20
    /// How much of a text attachment reaches the model with the user's message.
    public static let textBlockBytes = 16 << 10
    /// The model's own `view_attachment` reads of a text file.
    public static let viewTextBytes = AssetLimits.textReadBytes
}

/// Why a file can't be attached or imported. `reason` is the one line shown on the chip.
public enum AttachmentReject: Error, Equatable, Sendable {
    case unsupportedType(String)
    case tooLarge(Int)
    case contentMismatch(String)
    case unreadable
    case tooMany(Int)
    case projectFull

    public var reason: String {
        switch self {
        case .unsupportedType(let ext):
            ext.isEmpty ? String(localized: "This file has no supported type.", bundle: .module)
                        : String(localized: "Can't attach .\(ext) files.", bundle: .module)
        case .tooLarge(let bytes):
            String(localized: "Too large (\(AssetSize.label(bytes))); the limit is \(AssetSize.label(AttachmentLimits.fileBytes)).",
                   bundle: .module)
        case .contentMismatch(let expected):
            Self.mismatch(expected)
        case .unreadable:
            String(localized: "Couldn't read this file.", bundle: .module)
        case .tooMany(let max):
            String(localized: "\(max) files per message.", bundle: .module)
        case .projectFull:
            String(localized: "Attachment storage is full (\(AssetSize.label(AttachmentLimits.projectBytes))).", bundle: .module)
        }
    }

    /// A whole sentence for each kind `MagicBytes.expectation` names; its English noun phrases also reach the model.
    private static func mismatch(_ expected: String) -> String {
        switch expected {
        case "a PNG": String(localized: "This file isn't a PNG.", bundle: .module)
        case "a JPEG": String(localized: "This file isn't a JPEG.", bundle: .module)
        case "a GIF": String(localized: "This file isn't a GIF.", bundle: .module)
        case "a WebP image": String(localized: "This file isn't a WebP image.", bundle: .module)
        case "a WAV file": String(localized: "This file isn't a WAV file.", bundle: .module)
        case "a HEIC image": String(localized: "This file isn't a HEIC image.", bundle: .module)
        case "an MP4 video": String(localized: "This file isn't an MP4 video.", bundle: .module)
        case "an M4A audio file": String(localized: "This file isn't an M4A audio file.", bundle: .module)
        case "a QuickTime video": String(localized: "This file isn't a QuickTime video.", bundle: .module)
        case "an MP3 file": String(localized: "This file isn't an MP3 file.", bundle: .module)
        case "a CAF audio file": String(localized: "This file isn't a CAF audio file.", bundle: .module)
        case "a PDF": String(localized: "This file isn't a PDF.", bundle: .module)
        default: String(localized: "This file isn't \(expected).", bundle: .module)
        }
    }
}
