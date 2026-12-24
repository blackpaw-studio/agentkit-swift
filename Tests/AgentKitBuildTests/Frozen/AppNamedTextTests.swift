import AgentKit
import Foundation
import Testing
@testable import AgentKitBuild

/// Every text that names the app, exactly as Appwright shows it. The name comes from the host; `HostTextTests` runs the
/// same lines with other names.
@Suite struct AppNamedTextTests {
    struct Line: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let text: @Sendable (BuildHost) -> String?
        let expected: String

        init(_ name: String, _ text: @escaping @Sendable (BuildHost) -> String?, _ expected: String) {
            testDescription = name
            self.text = text
            self.expected = expected
        }
    }

    /// Localized, in English.
    static let localized: [Line] = [
        Line("the download's answer is unexpected", { SDKProblem.download(.unexpectedResponse(204), host: $0).message },
             "Apple's server answered in a way Appwright didn't expect. Try again."),
        Line("no SDK file list for a download", { SDKProblem.download(.indexUnavailable, host: $0).message },
             "Appwright couldn't read its list of SDK files. Update Appwright, then try again."),
        Line("no SDK file list for an import", { SDKProblem.importing(.indexUnavailable, version: "27.2", host: $0).message },
             "Appwright couldn't read its list of SDK files. Update Appwright, then try again."),
        Line("an SDK needs a newer app, title", { SDKProblem.download(.updateRequired, host: $0).title },
             "Update Appwright"),
        Line("an SDK needs a newer app", { SDKProblem.download(.updateRequired, host: $0).message },
             "This iOS SDK needs a newer version of Appwright."),
        Line("an import of an unknown SDK", { SDKProblem.importing(.unsupportedVersion("99.0"), version: "27.2", host: $0).message },
             "This version of Appwright can't use the iOS 99.0 SDK."),
        Line("a project on an unknown SDK", {
            MissingSDKPrompt.resolve(projectVersion: "99.0", installed: ["27.2"], catalog: .bundled, defaultVersion: "27.2", host: $0)?.message
        }, "This version of Appwright can't download that SDK."),
        Line("no linker runtime", { missingRuntime($0)?.description(for: .user) },
             "this build of Appwright is missing its linker runtime (libclang_rt.ios.a)"),
        Line("no linker runtime, for the model", { missingRuntime($0)?.description(for: .model) },
             "this build of Appwright is missing its linker runtime (libclang_rt.ios.a)"),
        Line("a key the app manages", { InfoPlistWarning(key: "CFBundleIdentifier", line: 3).diagnostic(for: .user, host: $0).message },
             "Appwright manages CFBundleIdentifier, so the value here is ignored"),
        Line("a key the app manages, for the model", { InfoPlistWarning(key: "CFBundleIdentifier", line: 3).diagnostic(for: .model, host: $0).message },
             "Appwright manages CFBundleIdentifier, so the value here is ignored"),
        Line("a key an import drops", { ImportReport.KeyDropReason.setByHost.text(host: $0) },
             "Appwright sets it"),
        Line("a zip feature that isn't supported", { ProjectZipError.unsupported("zip64", appName: $0.agentIdentity.appName).errorDescription },
             "The zip uses a feature Appwright can't read (zip64)."),
        Line("an unreadable icon", { host in
            do throws(AppIconImageError) {
                _ = try AppIconImage.icon(Data("not an image".utf8), host: host)
                return nil
            } catch {
                return error.description(for: .user)
            }
        },
             "The file is damaged or isn't an image Appwright can read. Try a PNG or JPEG."),
        Line("no signer", { host in
            let validator = SigningCertificateValidator(host: host, read: { _ in .signerUnavailable })
            guard case .failure(let rejection) = validator.validate(ImportedCertificate(p12: Data(), password: "")) else { return nil }
            return rejection.errorDescription
        },
             "Signing support couldn't load, so the certificate can't be checked. Reinstall Appwright and try again. "
                + "Your current certificate is unchanged."),
        Line("a certificate link for another app", { host in
            guard case .failure(let error) = CertificateCallback.parse(URL(string: "another-app://certificate")!, host: host) else { return nil }
            return error.errorDescription
        },
             "The certificate link was not meant for Appwright."),
        Line("the API key step", { AgentKeySetupCopy.message(host: $0) },
             "The agent uses your own API key from an AI provider. You pay the provider directly; Appwright never sees your key."),
    ]

    /// English everywhere: a guest app's code, the agent or a log reads these.
    static let english: [Line] = [
        Line("attachments", { GuestNotifyError.unsupported("attachments").message(host: $0) },
             "Attachments aren't supported in Appwright."),
        Line("custom sounds", { GuestNotifyError.unsupported("customSound").message(host: $0) },
             "Custom sounds aren't supported in Appwright; use the default sound."),
        Line("notification categories", { GuestNotifyError.unsupported("category").message(host: $0) },
             "Notification actions and categories aren't supported in Appwright."),
        Line("location triggers", { GuestNotifyError.unsupported("location").message(host: $0) },
             "Location triggers aren't supported in Appwright."),
        Line("other triggers", { GuestNotifyError.unsupported("otherTrigger").message(host: $0) },
             "Only time-interval and calendar triggers are supported in Appwright."),
        Line("a newer notification feature", { GuestNotifyError.unsupported("anything else").message(host: $0) },
             "This notification feature isn't supported in Appwright."),
        Line("no test support", { host in
            let nowhere = URL(fileURLWithPath: "/nonexistent")
            let layout = ToolchainLayout(resources: nowhere, frameworks: nowhere, sdks: SDKLocator(sdkRoot: nowhere, bundleResources: nowhere),
                                         runtimeCache: nowhere, host: host, testingPin: nil)
            guard case .missing(let detail) = layout.testing(for: .device, projectSDK: "27.3") else { return nil }
            return detail
        }, "this build of Appwright has no test support"),
        Line("the generated test runner's first line", { GuestTestMain.source(host: $0).components(separatedBy: "\n").first },
             "// Generated by Appwright for a tests build. Do not edit."),
        Line("the generated test runner's log prefix", {
            GuestTestMain.source(host: $0).components(separatedBy: "\n").first { $0.contains("standardError") }?.trimmingCharacters(in: .whitespaces)
        }, #"FileHandle.standardError.write(Data("appwright: \(message)\n".utf8))"#),
    ]

    @Test(arguments: localized + english) func readsAsInAppwright(_ line: Line) {
        #expect(line.text(.appwright) == line.expected)
    }

    /// The linker runtime's refusal, as a store with nothing bundled gives it.
    private static func missingRuntime(_ host: BuildHost) -> ClangRuntimeStore.Failure? {
        let nowhere = URL(fileURLWithPath: "/nonexistent")
        do {
            _ = try ClangRuntimeStore(bundled: nowhere, cache: nowhere, host: host).path(for: "libclang_rt.ios.a")
            return nil
        } catch {
            return error as? ClangRuntimeStore.Failure
        }
    }
}
