import Foundation

/// Persisted manifest for one on-device project (`project.json`). ``ProjectStore`` reads and writes it; the project's
/// Swift files sit beside it in the same folder.
public struct Project: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public var name: String
    public var displayName: String
    public let bundleID: String
    public var fileOrder: [String]
    public var icon: AppIcon
    /// Names of the files in `Assets/`, in display order. The disk is the source of truth; `ProjectStore.load` reconciles.
    public var assetOrder: [String]
    /// True while `name` is still the placeholder derived from the agent's prompt, so the agent may replace it with a
    /// proper one. Cleared by any rename; manifests written before it existed decode as false, so their names are never touched.
    public var nameIsAutomatic: Bool
    /// Network domains (`host[:port]`, canonical) the user approved for this app, in approval order. Approval is
    /// consent, not enforcement. Manifests written before it existed decode as empty.
    public var allowedDomains: [String]
    /// The starter template the project was created from; nil for projects made before templates existed.
    public var template: ProjectTemplate?
    /// Compiler settings for the app module. Manifests written before they existed decode as the defaults.
    public var build: BuildSettings
    /// The GitHub repo the project was imported from; nil for projects made here or imported from a zip.
    public var origin: ProjectOrigin?
    /// What a `.supplied` template is saved as: the app's own name for it (`ProjectStore(suppliedTemplateName:)`). Nil saves
    /// it as `supplied`; never set for the other templates.
    public var suppliedTemplateName: String?

    public init(id: UUID, name: String, displayName: String, bundleID: String, fileOrder: [String],
                icon: AppIcon? = nil, assetOrder: [String] = [], nameIsAutomatic: Bool = false,
                allowedDomains: [String] = [], template: ProjectTemplate? = nil,
                build: BuildSettings = .default, origin: ProjectOrigin? = nil, suppliedTemplateName: String? = nil) {
        self.suppliedTemplateName = template == .supplied ? suppliedTemplateName : nil
        self.build = build
        self.origin = origin
        self.allowedDomains = allowedDomains
        self.template = template
        self.id = id
        self.name = name
        self.displayName = displayName
        self.bundleID = bundleID
        self.fileOrder = fileOrder
        self.icon = icon ?? .derived(from: name)
        self.assetOrder = assetOrder
        self.nameIsAutomatic = nameIsAutomatic
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, displayName, bundleID, fileOrder, icon, assetOrder, nameIsAutomatic, allowedDomains, template, build, origin
    }

    /// The `userInfo` key of a decoder that should open this name as `.supplied` (a `String`). Without it, as for any name
    /// this version doesn't know, the decode fails.
    public static let suppliedTemplateNameKey = CodingUserInfoKey(rawValue: "suppliedTemplateName")!

    /// Manifests written before the home screen have no `icon`; derive one from the name.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let name = try c.decode(String.self, forKey: .name)
        let templateName = try c.decodeIfPresent(String.self, forKey: .template)
        let suppliedName = decoder.userInfo[Self.suppliedTemplateNameKey] as? String
        let template = try templateName.map { raw -> ProjectTemplate in
            if let known = ProjectTemplate(rawValue: raw) { return known }
            guard raw == suppliedName else {
                throw DecodingError.dataCorruptedError(forKey: .template, in: c,
                                                       debugDescription: "Cannot initialize ProjectTemplate from invalid String value \(raw)")
            }
            return .supplied
        }
        self.init(id: try c.decode(UUID.self, forKey: .id),
                  name: name,
                  displayName: try c.decode(String.self, forKey: .displayName),
                  bundleID: try c.decode(String.self, forKey: .bundleID),
                  fileOrder: try c.decode([String].self, forKey: .fileOrder),
                  icon: try c.decodeIfPresent(AppIcon.self, forKey: .icon),
                  assetOrder: try c.decodeIfPresent([String].self, forKey: .assetOrder) ?? [],
                  nameIsAutomatic: try c.decodeIfPresent(Bool.self, forKey: .nameIsAutomatic) ?? false,
                  allowedDomains: try c.decodeIfPresent([String].self, forKey: .allowedDomains) ?? [],
                  template: template,
                  build: try c.decodeIfPresent(BuildSettings.self, forKey: .build) ?? .default,
                  origin: try c.decodeIfPresent(ProjectOrigin.self, forKey: .origin),
                  suppliedTemplateName: template == .supplied && templateName != ProjectTemplate.supplied.rawValue ? templateName : nil)
    }

    /// As the synthesized encoding, except that a `.supplied` template is written under `suppliedTemplateName` when set.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(displayName, forKey: .displayName)
        try c.encode(bundleID, forKey: .bundleID)
        try c.encode(fileOrder, forKey: .fileOrder)
        try c.encode(icon, forKey: .icon)
        try c.encode(assetOrder, forKey: .assetOrder)
        try c.encode(nameIsAutomatic, forKey: .nameIsAutomatic)
        try c.encode(allowedDomains, forKey: .allowedDomains)
        try c.encodeIfPresent(template.map { $0 == .supplied ? suppliedTemplateName ?? $0.rawValue : $0.rawValue }, forKey: .template)
        try c.encode(build, forKey: .build)
        try c.encodeIfPresent(origin, forKey: .origin)
    }
}

/// What `ProjectStore.list()` found in the projects folder.
public struct ProjectListing: Sendable {
    public let projects: [Project]
    /// Directories whose manifest is missing or corrupt.
    public let skipped: [URL]
    /// Set when the projects folder exists but couldn't be read. Never set for a folder that is simply absent.
    public let readError: (any Error)?
    /// The projects folder doesn't exist at all (as opposed to existing and being empty).
    public let isRootMissing: Bool

    public init(projects: [Project] = [], skipped: [URL] = [], readError: (any Error)? = nil,
                isRootMissing: Bool = false) {
        self.projects = projects
        self.skipped = skipped
        self.readError = readError
        self.isRootMissing = isRootMissing
    }
}

/// Result of the most recent build, stored in `last-build.json` (not part of the manifest).
public struct LastBuild: Codable, Equatable, Sendable {
    public let succeeded: Bool
    public let finishedAt: Date
    public let summary: String
    /// Fingerprint of the sources (and toolchain) that produced `executablePath`; set only after a successful link.
    public let sourceDigest: String?
    /// The linked executable kept for reuse, relative to the project folder (`.build/<Name>`).
    public let executablePath: String?

    public init(succeeded: Bool, finishedAt: Date, summary: String, sourceDigest: String? = nil, executablePath: String? = nil) {
        self.succeeded = succeeded
        self.finishedAt = finishedAt
        self.summary = summary
        self.sourceDigest = sourceDigest
        self.executablePath = executablePath
    }
}

public enum ProjectStoreError: Error, Equatable, AudienceDescribing {
    case emptyName
    case invalidFileName(String)
    case duplicateFileName(String)
    case fileNotFound(String)
    case projectNotFound(UUID)
    case invalidFileOrder
    /// A new project with no files at all (a template that supplies none, and no `files:` given).
    case noFiles
    /// A `Tests/` file named like an app file: tests compile into the app module, so the names would collide.
    case testNameClash(String)
    /// A `Tests/` file with `@main`: a tests build has its own entry point.
    case testHasMain(String)

    public func description(for audience: TextAudience) -> String { text.string(for: audience) }

    private var text: LocalizedStringResource {
        switch self {
        case .emptyName: LocalizedStringResource("Name can't be empty.", bundle: .module)
        case .invalidFileName(let n): LocalizedStringResource("“\(n)” isn't a valid file name. Use a plain name ending in .swift, or Tests/<name>.swift for a test file.", bundle: .module)
        case .testNameClash(let n): LocalizedStringResource("\(n) has the same name as an app file. Tests compile into the app, so give the test file its own name, such as \(URL(fileURLWithPath: n).deletingPathExtension().lastPathComponent)Tests.swift.", bundle: .module)
        case .testHasMain(let n): LocalizedStringResource("\(n) contains @main. Test files can't declare an entry point; remove @main (the app's own stays in its app file).", bundle: .module)
        case .duplicateFileName(let n): LocalizedStringResource("A file named “\(n)” already exists.", bundle: .module)
        case .fileNotFound(let n): LocalizedStringResource("No file named “\(n)”.", bundle: .module)
        case .projectNotFound: LocalizedStringResource("Project not found.", bundle: .module)
        case .invalidFileOrder: LocalizedStringResource("The new file order doesn't match the project's files.", bundle: .module)
        case .noFiles: LocalizedStringResource("A new project needs at least one file.", bundle: .module)
        }
    }
}

/// A starter project: the files a new project begins with. Each is two to four idiomatic SwiftUI files.
public enum ProjectTemplate: String, Codable, CaseIterable, Sendable {
    case blank, list, timer, game
    /// Files the app supplies (`ProjectStore.create(files:)`), not a starter from here. Not offered by a template picker:
    /// `allCases` stays the four starters. A store can save it under the app's own name (`suppliedTemplateName`).
    case supplied

    public static var allCases: [ProjectTemplate] { [.blank, .list, .timer, .game] }

    public var name: String {
        switch self {
        case .blank: String(localized: "Blank", bundle: .module, comment: "Project template")
        case .list: String(localized: "List", bundle: .module, comment: "Project template")
        case .timer: String(localized: "Timer", bundle: .module, comment: "Project template")
        case .game: String(localized: "Game", bundle: .module, comment: "Project template")
        case .supplied: String(localized: "Supplied", bundle: .module, comment: "Project template")
        }
    }

    /// One line for the template picker.
    public var summary: String {
        switch self {
        case .blank: String(localized: "A button and a counter, ready to rewrite.", bundle: .module)
        case .list: String(localized: "A SwiftData list with add, edit and delete, and a detail screen.", bundle: .module)
        case .timer: String(localized: "A countdown with start, pause and reset.", bundle: .module)
        case .game: String(localized: "A SpriteKit game: tap the orbs and keep score.", bundle: .module)
        case .supplied: String(localized: "Files the app supplied.", bundle: .module)
        }
    }

    /// App.swift first; the order is the project's `fileOrder`.
    public var files: [(name: String, contents: String)] {
        switch self {
        case .blank: Self.blankFiles
        case .list: Self.listFiles
        case .timer: Self.timerFiles
        case .game: Self.gameFiles
        case .supplied: []
        }
    }

    private static let blankFiles: [(name: String, contents: String)] = [
        ("App.swift", """
        import SwiftUI

        @main
        struct GuestApp: App {
            var body: some Scene {
                WindowGroup { ContentView() }
            }
        }

        """),
        ("ContentView.swift", """
        import SwiftUI

        struct ContentView: View {
            @State private var count = 0

            var body: some View {
                VStack(spacing: 16) {
                    Text("Hello, world!")
                    Button("Tapped \\(count) times") { count += 1 }
                }
                .padding()
            }
        }

        """),
    ]
}

/// Whether a name typed into a prompt could be accepted, so the UI can disable its confirm button
/// instead of showing an error after the fact. Uses the same rule as the store.
public enum NameDraft {
    public static func isSubmittable(_ draft: String) -> Bool {
        (try? ProjectStore.validName(draft)) != nil
    }
}
