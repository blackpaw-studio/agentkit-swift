import AgentKit
import Foundation
import Testing
@testable import AgentKitBuild

/// Every text that names the app, exactly as Appwright shows it. The name is still written into the source.
@Suite struct AppNamedTextTests {
    struct Line: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let text: @Sendable () -> String?
        let expected: String

        init(_ name: String, _ text: @escaping @Sendable () -> String?, _ expected: String) {
            testDescription = name
            self.text = text
            self.expected = expected
        }
    }

    /// Localized, in English.
    static let localized: [Line] = [
        Line("the download's answer is unexpected", { SDKProblem.download(.unexpectedResponse(204)).message },
             "Apple's server answered in a way Appwright didn't expect. Try again."),
        Line("no SDK file list for a download", { SDKProblem.download(.indexUnavailable).message },
             "Appwright couldn't read its list of SDK files. Update Appwright, then try again."),
        Line("no SDK file list for an import", { SDKProblem.importing(.indexUnavailable, version: "27.2").message },
             "Appwright couldn't read its list of SDK files. Update Appwright, then try again."),
        Line("an SDK needs a newer app, title", { SDKProblem.download(.updateRequired).title },
             "Update Appwright"),
        Line("an SDK needs a newer app", { SDKProblem.download(.updateRequired).message },
             "This iOS SDK needs a newer version of Appwright."),
        Line("an import of an unknown SDK", { SDKProblem.importing(.unsupportedVersion("99.0"), version: "27.2").message },
             "This version of Appwright can't use the iOS 99.0 SDK."),
        Line("a project on an unknown SDK", {
            MissingSDKPrompt.resolve(projectVersion: "99.0", installed: ["27.2"], catalog: .bundled, defaultVersion: "27.2")?.message
        }, "This version of Appwright can't download that SDK."),
        Line("no linker runtime", { ClangRuntimeStore.Failure.missing("libclang_rt.ios.a").description(for: .user) },
             "this build of Appwright is missing its linker runtime (libclang_rt.ios.a)"),
        Line("no linker runtime, for the model", { ClangRuntimeStore.Failure.missing("libclang_rt.ios.a").description(for: .model) },
             "this build of Appwright is missing its linker runtime (libclang_rt.ios.a)"),
        Line("a key the app manages", { InfoPlistWarning(key: "CFBundleIdentifier", line: 3).diagnostic(for: .user).message },
             "Appwright manages CFBundleIdentifier, so the value here is ignored"),
        Line("a key the app manages, for the model", { InfoPlistWarning(key: "CFBundleIdentifier", line: 3).diagnostic(for: .model).message },
             "Appwright manages CFBundleIdentifier, so the value here is ignored"),
        Line("a key an import drops", { ImportReport.KeyDropReason.setByAppwright.text },
             "Appwright sets it"),
        Line("a zip feature that isn't supported", { ProjectZipError.unsupported("zip64").errorDescription },
             "The zip uses a feature Appwright can't read (zip64)."),
        Line("an unreadable icon", { AppIconImageError.unreadable.description(for: .user) },
             "The file is damaged or isn't an image Appwright can read. Try a PNG or JPEG."),
        Line("no signer", { CertificateImportRejection.signerUnavailable.errorDescription },
             "Signing support couldn't load, so the certificate can't be checked. Reinstall Appwright and try again. "
                + "Your current certificate is unchanged."),
        Line("a certificate link for another app", { CertificateCallbackError.wrongScheme.errorDescription },
             "The certificate link was not meant for Appwright."),
        Line("the API key step", { AgentKeySetupCopy.message },
             "The agent uses your own API key from an AI provider. You pay the provider directly; Appwright never sees your key."),
    ]

    /// English everywhere: a guest app's code, the agent or a log reads these.
    static let english: [Line] = [
        Line("attachments", { GuestNotifyError.unsupported("attachments").message },
             "Attachments aren't supported in Appwright."),
        Line("custom sounds", { GuestNotifyError.unsupported("customSound").message },
             "Custom sounds aren't supported in Appwright; use the default sound."),
        Line("notification categories", { GuestNotifyError.unsupported("category").message },
             "Notification actions and categories aren't supported in Appwright."),
        Line("location triggers", { GuestNotifyError.unsupported("location").message },
             "Location triggers aren't supported in Appwright."),
        Line("other triggers", { GuestNotifyError.unsupported("otherTrigger").message },
             "Only time-interval and calendar triggers are supported in Appwright."),
        Line("a newer notification feature", { GuestNotifyError.unsupported("anything else").message },
             "This notification feature isn't supported in Appwright."),
        Line("no test support", {
            let nowhere = URL(fileURLWithPath: "/nonexistent")
            let layout = ToolchainLayout(resources: nowhere, frameworks: nowhere, sdks: SDKLocator(sdkRoot: nowhere, bundleResources: nowhere),
                                         runtimeCache: nowhere, testingPin: nil)
            guard case .missing(let detail) = layout.testing(for: .device, projectSDK: "27.3") else { return nil }
            return detail
        }, "this build of Appwright has no test support"),
        Line("the generated test runner's first line", { GuestTestMain.source().components(separatedBy: "\n").first },
             "// Generated by Appwright for a tests build. Do not edit."),
        Line("the generated test runner's log prefix", {
            GuestTestMain.source().components(separatedBy: "\n").first { $0.contains("standardError") }?.trimmingCharacters(in: .whitespaces)
        }, #"FileHandle.standardError.write(Data("appwright: \(message)\n".utf8))"#),
    ]

    @Test(arguments: localized + english) func readsAsInAppwright(_ line: Line) {
        #expect(line.text() == line.expected)
    }
}
