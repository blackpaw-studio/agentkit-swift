import Foundation

/// What one package at one tag offers on this device.
public struct PackageInspection: Equatable, Sendable {
    public let manifest: PackageManifest
    /// Library products whose whole target closure can be built here.
    public let usableProducts: [String]
    /// Library products that can't be built, with the reason.
    public let unusableProducts: [String: String]
    /// Products of other packages the usable products need.
    public let external: [ExternalDependency]
    /// The user's text for reasons in `unusableProducts`, keyed by the English.
    var userReasons: [String: String] = [:]

    public init(manifest: PackageManifest, usableProducts: [String], unusableProducts: [String: String], external: [ExternalDependency]) {
        self.manifest = manifest; self.usableProducts = usableProducts; self.unusableProducts = unusableProducts; self.external = external
    }
}

/// Network and disk behind the resolver: release tags, and a package's manifest and validation at a tag.
public protocol PackageInspecting: Sendable {
    func tags(of identity: PackageIdentity) async throws -> [PackageTag]
    func inspect(_ identity: PackageIdentity, tag: PackageTag) async throws -> PackageInspection
}

public struct ResolvedPin: Equatable, Sendable {
    public let identity: PackageIdentity
    public let tag: PackageTag
    /// Packages this one needs, in the order its manifest lists them.
    public let dependencies: [PackageIdentity]
    public let products: [String]

    public init(identity: PackageIdentity, tag: PackageTag, dependencies: [PackageIdentity], products: [String]) {
        self.identity = identity; self.tag = tag; self.dependencies = dependencies; self.products = products
    }
}

public struct PackageResolution: Equatable, Sendable {
    /// Roots first, then what they need, breadth first.
    public let pins: [ResolvedPin]
    public init(pins: [ResolvedPin]) { self.pins = pins }
}

public enum PackageResolverError: Error, Equatable, Sendable, AudienceDescribing {
    case conflict(package: String, first: String, second: String)
    case noMatchingVersion(package: String, requirement: String, available: [String])
    case tooManyPackages
    case unsupportedDependency(requirer: String, dependency: String, reason: String)
    case notGitHub(requirer: String, url: String)
    case unknownDependency(requirer: String, name: String)
    case noUsableProduct(package: String, reason: String)
    case productUnbuildable(requirer: String, dependency: String, product: String, reason: String)
    case didNotConverge

    public var message: String { description(for: .user) }

    public func description(for audience: TextAudience) -> String { description(for: audience, userReasons: [:]) }

    func description(for audience: TextAudience, userReasons: [String: String]) -> String {
        func why(_ english: String) -> String {
            audience == .model ? english : userReasons[english] ?? PackageReason.userText(english)
        }
        let text = switch self {
        case .conflict(let package, let first, let second):
            LocalizedStringResource("Version conflict on \(package): \(Self.need(first, for: audience)), but \(Self.need(second, for: audience)).",
                                    bundle: .module)
        case .noMatchingVersion(let package, let requirement, let available):
            available.isEmpty
                ? LocalizedStringResource("\(package) has no release matching \(Self.requirement(requirement, for: audience)) (releases: none).",
                                          bundle: .module)
                : LocalizedStringResource("\(package) has no release matching \(Self.requirement(requirement, for: audience)) (releases: \(available.joined(separator: ", "))).",
                                          bundle: .module)
        case .tooManyPackages:
            LocalizedStringResource("This would need more than \(String(PackageLimits.maxPackages)) packages, which is the most a project can use.",
                                    bundle: .module)
        case .unsupportedDependency(let requirer, let dependency, let reason):
            LocalizedStringResource("\(Self.requirer(requirer, for: audience)) depends on \(dependency), but \(why(reason)).",
                                    bundle: .module)
        case .notGitHub(let requirer, let url):
            LocalizedStringResource("\(Self.requirer(requirer, for: audience)) depends on \(url), and only GitHub packages work.",
                                    bundle: .module)
        case .unknownDependency(let requirer, let name):
            LocalizedStringResource("\(Self.requirer(requirer, for: audience)) needs \(name), but Package.swift doesn't say which package provides it.",
                                    bundle: .module)
        case .noUsableProduct(let package, let reason):
            LocalizedStringResource("\(package) has nothing that can be built here: \(why(reason)).", bundle: .module)
        case .productUnbuildable(let requirer, let dependency, let product, let reason):
            LocalizedStringResource("\(Self.requirer(requirer, for: audience)) needs \(product) from \(dependency), which can't be built here: \(why(reason)).",
                                    bundle: .module)
        case .didNotConverge: LocalizedStringResource("The package versions couldn't be settled.", bundle: .module)
        }
        return text.string(for: audience)
    }

    /// The resolver's name for the project itself, among package ids.
    static let project = "your project"

    private static func requirer(_ english: String, for audience: TextAudience) -> String {
        guard english == project else { return english }
        return LocalizedStringResource("your project", bundle: .module).string(for: audience)
    }

    private static func requirement(_ english: String, for audience: TextAudience) -> String {
        guard english == "any release" else { return english }
        return LocalizedStringResource("any release", bundle: .module).string(for: audience)
    }

    /// One side of a conflict, "<who> needs <requirement>".
    private static func need(_ english: String, for audience: TextAudience) -> String {
        guard audience == .user, let split = english.range(of: " needs ") else { return english }
        let who = requirer(String(english[..<split.lowerBound]), for: audience)
        let what = requirement(String(english[split.upperBound...]), for: audience)
        return LocalizedStringResource("\(who) needs \(what)", bundle: .module).string(for: audience)
    }
}

/// Picks, for every package reachable from the roots, the newest tag that satisfies every requirement placed on it.
/// A requirement that invalidates an earlier pick re-picks and re-reads that package's dependencies; there is no
/// backtracking to an older tag of the requirer.
public struct PackageResolver: Sendable {
    public struct Root: Sendable {
        public let identity: PackageIdentity
        public let requirement: VersionRequirement
        public init(identity: PackageIdentity, requirement: VersionRequirement) { self.identity = identity; self.requirement = requirement }
    }

    private static let maxPasses = 60

    private let inspector: any PackageInspecting
    private let maxPackages: Int

    public init(inspector: any PackageInspecting, maxPackages: Int = PackageLimits.maxPackages) {
        self.inspector = inspector; self.maxPackages = maxPackages
    }

    private struct Constraint { let requirer: String; let requirement: VersionRequirement }
    private struct Pick { let tag: PackageTag; let inspection: PackageInspection; let dependencies: [PackageIdentity] }

    public func resolve(roots: [Root]) async throws -> PackageResolution {
        var userReasons: [String: String] = [:]
        return try await resolve(roots: roots, userReasons: &userReasons)
    }

    /// Also collects the user's text for the reasons an error may name, for `description(for:userReasons:)`.
    func resolve(roots: [Root], userReasons: inout [String: String]) async throws -> PackageResolution {
        var constraints: [PackageIdentity: [Constraint]] = [:]
        var order: [PackageIdentity] = []
        var picks: [PackageIdentity: Pick] = [:]
        var tagCache: [PackageIdentity: [PackageTag]] = [:]
        let rootIDs = roots.map(\.identity)
        for root in roots {
            if constraints[root.identity] == nil { order.append(root.identity) }
            constraints[root.identity, default: []].append(Constraint(requirer: PackageResolverError.project, requirement: root.requirement))
        }

        for _ in 0..<Self.maxPasses {
            var changed = false
            var index = 0
            while index < order.count {
                let id = order[index]; index += 1
                guard let active = constraints[id], !active.isEmpty else { continue }
                let requirement = try intersect(active, package: id)
                let tags: [PackageTag]
                if let cached = tagCache[id] { tags = cached } else { tags = try await inspector.tags(of: id); tagCache[id] = tags }
                guard let tag = tags.filter({ requirement.contains($0.version) }).max(by: { $0.version < $1.version }) else {
                    throw PackageResolverError.noMatchingVersion(package: id.id, requirement: requirement.description,
                                                                available: tags.map(\.version).sorted().map(\.description))
                }
                if picks[id]?.tag == tag { continue }
                let inspection = try await inspector.inspect(id, tag: tag)
                userReasons.merge(inspection.userReasons) { first, _ in first }
                if rootIDs.contains(id), inspection.usableProducts.isEmpty {
                    let reason = inspection.unusableProducts.sorted { $0.key < $1.key }.first?.value ?? "it has no library products"
                    throw PackageResolverError.noUsableProduct(package: id.id, reason: reason)
                }
                let wanted = try dependencies(of: id, inspection: inspection)
                for list in constraints.keys { constraints[list]?.removeAll { $0.requirer == id.id } }
                for (dependency, requirement) in wanted {
                    if constraints[dependency] == nil || constraints[dependency]!.isEmpty, !order.contains(dependency) { order.append(dependency) }
                    constraints[dependency, default: []].append(Constraint(requirer: id.id, requirement: requirement))
                }
                picks[id] = Pick(tag: tag, inspection: inspection, dependencies: wanted.map(\.0))
                changed = true
                if reachable(rootIDs, picks).count > maxPackages { throw PackageResolverError.tooManyPackages }
            }
            if !changed {
                let pins = reachable(rootIDs, picks).map { id -> ResolvedPin in
                    let pick = picks[id]!
                    return ResolvedPin(identity: id, tag: pick.tag, dependencies: pick.dependencies, products: pick.inspection.usableProducts)
                }
                try verifyProducts(pins: pins, picks: picks)
                return PackageResolution(pins: pins)
            }
        }
        throw PackageResolverError.didNotConverge
    }

    // MARK: Pieces

    private func intersect(_ constraints: [Constraint], package: PackageIdentity) throws -> VersionRequirement {
        var accumulated = constraints[0].requirement
        for (index, constraint) in constraints.enumerated().dropFirst() {
            guard let next = accumulated.intersection(constraint.requirement) else {
                let earlier = constraints[..<index].first { $0.requirement.intersection(constraint.requirement) == nil } ?? constraints[0]
                throw PackageResolverError.conflict(
                    package: package.id,
                    first: "\(earlier.requirer) needs \(earlier.requirement.description)",
                    second: "\(constraint.requirer) needs \(constraint.requirement.description)")
            }
            accumulated = next
        }
        return accumulated
    }

    /// The packages `inspection`'s usable products need, with the requirement on each.
    private func dependencies(of id: PackageIdentity, inspection: PackageInspection) throws -> [(PackageIdentity, VersionRequirement)] {
        var result: [(PackageIdentity, VersionRequirement)] = []
        for need in inspection.external {
            let dependency = try match(need, in: inspection.manifest, requirer: id)
            let identity: PackageIdentity
            do { identity = try PackageURL.normalize(dependency.url) }
            catch { throw PackageResolverError.notGitHub(requirer: id.id, url: dependency.url) }
            guard case .versions(let requirement) = dependency.requirement else {
                guard case .unsupported(let reason) = dependency.requirement else { continue }
                throw PackageResolverError.unsupportedDependency(requirer: id.id, dependency: identity.id, reason: reason)
            }
            if !result.contains(where: { $0.0 == identity }) { result.append((identity, requirement)) }
        }
        return result
    }

    private func match(_ need: ExternalDependency, in manifest: PackageManifest, requirer: PackageIdentity) throws -> PackageManifest.Dependency {
        guard let found = manifest.dependency(for: need) else {
            throw PackageResolverError.unknownDependency(requirer: requirer.id, name: need.package ?? need.product)
        }
        return found
    }

    private func reachable(_ roots: [PackageIdentity], _ picks: [PackageIdentity: Pick]) -> [PackageIdentity] {
        var seen: [PackageIdentity] = []
        var queue = roots
        while !queue.isEmpty {
            let id = queue.removeFirst()
            guard !seen.contains(id), let pick = picks[id] else { continue }
            seen.append(id)
            queue += pick.dependencies
        }
        return seen
    }

    private func verifyProducts(pins: [ResolvedPin], picks: [PackageIdentity: Pick]) throws {
        for pin in pins {
            guard let pick = picks[pin.identity] else { continue }
            for need in pick.inspection.external {
                guard let dependency = try? match(need, in: pick.inspection.manifest, requirer: pin.identity),
                      let identity = try? PackageURL.normalize(dependency.url), let dependencyPick = picks[identity] else { continue }
                if !dependencyPick.inspection.usableProducts.contains(need.product) {
                    let reason = dependencyPick.inspection.unusableProducts[need.product] ?? "it isn't a library product"
                    throw PackageResolverError.productUnbuildable(requirer: pin.identity.id, dependency: identity.id,
                                                                  product: need.product, reason: reason)
                }
            }
        }
    }
}
