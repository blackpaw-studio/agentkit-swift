import Foundation

/// A project's packages to look at and not to change, for a run that has no package tools: `list_files` still names them.
public struct ListedPackages: AgentPackageManaging {
    private let packages: any AgentPackageManaging
    public init(_ packages: any AgentPackageManaging) { self.packages = packages }

    public func list(imports: Set<String>) async throws -> [InstalledPackage] { try await packages.list(imports: imports) }

    public func add(url: String, version: String?, progress: @escaping @Sendable (PackageProgress) -> Void) async throws -> InstalledPackage {
        throw Self.cantChange
    }

    public func remove(name: String) async throws { throw Self.cantChange }

    private static let cantChange = PackageManagerError(localized: LocalizedStringResource("Packages can't be changed here.", bundle: .module))
}
