import Testing
import Foundation
import AgentKit
@testable import AgentKitBuild

@Suite struct ExportPlistTests {
    private let original: [String: Any] = [
        "CFBundleIdentifier": "com.example.guest.abc",
        "CFBundleExecutable": "Timer",
        "CFBundleDisplayName": "old",
        "CFBundleShortVersionString": "0.9",
        "CFBundleVersion": "41",
        "MinimumOSVersion": testMinOS,
        "UIDeviceFamily": [1, 2],
    ]

    private func patched(usage: [String: String] = ["NSCameraUsageDescription": "Camera please"]) -> [String: Any] {
        ExportPlist.patched(original, displayName: "Timer App", bundleVersion: "42.3", usageDescriptions: usage)
    }

    @Test func setsDisplayNameAndVersions() {
        let plist = patched()
        #expect(plist["CFBundleDisplayName"] as? String == "Timer App")
        #expect(plist["CFBundleShortVersionString"] as? String == "1.0")
        #expect(plist["CFBundleVersion"] as? String == "42.3")
    }

    @Test func keepsTheBundleIDAndEveryOtherKey() {
        let plist = patched()
        #expect(plist["CFBundleIdentifier"] as? String == "com.example.guest.abc")
        #expect(plist["CFBundleExecutable"] as? String == "Timer")
        #expect(plist["MinimumOSVersion"] as? String == testMinOS)
        #expect(plist["UIDeviceFamily"] as? [Int] == [1, 2])
    }

    @Test func iconKeysNameEveryFileOnPhoneAndPad() throws {
        let plist = patched()
        let phone = try #require(plist["CFBundleIcons"] as? [String: Any])
        let phonePrimary = try #require(phone["CFBundlePrimaryIcon"] as? [String: Any])
        #expect(phonePrimary["CFBundleIconFiles"] as? [String] == ["AppIcon60x60"])
        let pad = try #require(plist["CFBundleIcons~ipad"] as? [String: Any])
        let padPrimary = try #require(pad["CFBundlePrimaryIcon"] as? [String: Any])
        #expect(padPrimary["CFBundleIconFiles"] as? [String] == ["AppIcon60x60", "AppIcon76x76", "AppIcon83.5x83.5"])
    }

    @Test func everyDeclaredIconFileHasAPixelSize() {
        let sizes = Dictionary(uniqueKeysWithValues: ExportIcon.files.map { ($0.name, $0.pixels) })
        #expect(sizes == [
            "AppIcon60x60@2x.png": 120, "AppIcon60x60@3x.png": 180,
            "AppIcon76x76@2x.png": 152, "AppIcon83.5x83.5@2x.png": 167,
        ])
    }

    @Test func mergesUsageStrings() {
        let plist = patched(usage: ["NSCameraUsageDescription": "Camera please", "NSContactsUsageDescription": "Contacts"])
        #expect(plist["NSCameraUsageDescription"] as? String == "Camera please")
        #expect(plist["NSContactsUsageDescription"] as? String == "Contacts")
    }

    // MARK: With a project Info.plist

    private func project(_ values: [String: String]) throws -> ProjectInfoPlist {
        try InfoPlistMerge.parse(PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0))
    }

    @Test func theProjectsUsageStringWinsAndHostStringsFillTheGaps() throws {
        let plist = ExportPlist.patched(original, displayName: "Timer App", bundleVersion: "42.3",
                                        usageDescriptions: ["NSCameraUsageDescription": "Host camera", "NSContactsUsageDescription": "Host contacts"],
                                        project: try project(["NSCameraUsageDescription": "To scan eggs"]))
        #expect(plist["NSCameraUsageDescription"] as? String == "To scan eggs")
        #expect(plist["NSContactsUsageDescription"] as? String == "Host contacts")
    }

    @Test func theProjectsNameAndVersionSurviveButProtectedKeysDoNot() throws {
        let plist = ExportPlist.patched(original, displayName: "Timer App", bundleVersion: "42.3", usageDescriptions: [:],
                                        project: try project(["CFBundleDisplayName": "Egg Timer", "CFBundleShortVersionString": "2.3",
                                                              "CFBundleVersion": "1", "CFBundleIdentifier": "com.example.other"]))
        #expect(plist["CFBundleDisplayName"] as? String == "Egg Timer")
        #expect(plist["CFBundleShortVersionString"] as? String == "2.3")
        #expect(plist["CFBundleVersion"] as? String == "42.3")
        #expect(plist["CFBundleIdentifier"] as? String == "com.example.guest.abc")
    }

    @Test func doesNotMutateItsInput() {
        _ = patched()
        #expect(original["CFBundleVersion"] as? String == "41")
        #expect(original["CFBundleIcons"] == nil)
    }

    @Test func usageDescriptionsKeepOnlyNonEmptyUsageStrings() {
        let info: [String: Any] = [
            "NSCameraUsageDescription": "Camera",
            "NSContactsUsageDescription": "",
            "NSLocationWhenInUseUsageDescription": 7,
            "NSAppTransportSecurity": ["NSAllowsLocalNetworking": true],
            "CFBundleName": "Appwright",
            "NSFakeUsageDescriptionX": "no",
        ]
        #expect(ExportPlist.usageDescriptions(from: info) == ["NSCameraUsageDescription": "Camera"])
    }
}

@Suite struct ExportPlistLocalizationTests {
    /// An exported app keeps the region and languages the build wrote: dropping them makes iOS ignore the lprojs.
    @Test func keepsLocalizationKeys() {
        let plist = ExportPlist.patched(["CFBundleIdentifier": "a.b", "CFBundleDevelopmentRegion": "fr",
                                         "CFBundleLocalizations": ["en", "fr"]],
                                        displayName: "App", bundleVersion: "1", usageDescriptions: [:])
        #expect(plist["CFBundleDevelopmentRegion"] as? String == "fr")
        #expect(plist["CFBundleLocalizations"] as? [String] == ["en", "fr"])
    }
}
