import SwiftUI
import UniformTypeIdentifiers

/// How the composer's Files item shows the system file picker. The default is SwiftUI's `.fileImporter`; a host whose
/// installs can't use it (a picker that opens but won't select, on re-signed sideloads) sets its own through
/// `.environment(\.attachmentFileImporter, …)`. Picked URLs may be security-scoped (the stager opens the scope) or
/// copies; `didStage` is called when the picked files have been copied on, so a host can delete its own copies.
public struct AttachmentFileImporter: Sendable {
    public typealias Present = @MainActor @Sendable (_ content: AnyView, _ isPresented: Binding<Bool>,
                                                      _ onPicked: @escaping @MainActor ([URL]) -> Void) -> AnyView

    let present: Present
    /// Called with each picked URL once it has been staged.
    let didStage: @Sendable (URL) -> Void

    public init(present: @escaping Present, didStage: @escaping @Sendable (URL) -> Void = { _ in }) {
        self.present = present
        self.didStage = didStage
    }

    /// SwiftUI's `.fileImporter`, any file type, several at once.
    public static let standard = AttachmentFileImporter { content, isPresented, onPicked in
        AnyView(content.fileImporter(isPresented: isPresented, allowedContentTypes: [.data], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { onPicked(urls) }
        })
    }
}

private struct AttachmentFileImporterKey: EnvironmentKey {
    static let defaultValue = AttachmentFileImporter.standard
}

public extension EnvironmentValues {
    var attachmentFileImporter: AttachmentFileImporter {
        get { self[AttachmentFileImporterKey.self] }
        set { self[AttachmentFileImporterKey.self] = newValue }
    }
}
