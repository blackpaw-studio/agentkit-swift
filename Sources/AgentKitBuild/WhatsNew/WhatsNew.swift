import Foundation

/// What each release added, shown once on the first launch of a build that has an entry, and kept in Settings.
public enum WhatsNew {
    public struct Feature: Equatable, Sendable {
        /// An SF Symbol name.
        public let symbol: String
        public let title: String
        public let detail: String

        public init(symbol: String, title: String, detail: String) {
            self.symbol = symbol
            self.title = title
            self.detail = detail
        }
    }

    public struct Entry: Equatable, Sendable, Identifiable {
        /// The build number (`CURRENT_PROJECT_VERSION`); the marketing version stays at 1.0.
        public let build: Int
        /// The group header, e.g. "Version 1.0 (53)".
        public let title: String
        public let features: [Feature]

        public var id: Int { build }

        public init(build: Int, title: String, features: [Feature]) {
            self.build = build
            self.title = title
            self.features = features
        }
    }
}
