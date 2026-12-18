import Testing
import Foundation
@testable import AgentKit

@Suite struct KeyScreenRulesTests {
    private func rules(check: Bool = true, hasKey: Bool = false, draft: String = "", busy: Bool = false) -> KeyScreenRules {
        KeyScreenRules(supportsCheck: check, hasKey: hasKey, draft: draft, isBusy: busy)
    }

    @Test func saveNeedsANonEmptyTrimmedDraft() {
        #expect(!rules(draft: "").canSave)
        #expect(!rules(draft: "  \n ").canSave)
        #expect(rules(draft: " sk-abc ").canSave)
    }

    @Test func saveIsDisabledWhileBusy() {
        #expect(!rules(draft: "sk-abc", busy: true).canSave)
    }

    @Test func checkShowsOnlyWhenSupportedAndAKeyIsSaved() {
        #expect(rules(check: true, hasKey: true).showsCheck)
        #expect(!rules(check: true, hasKey: false).showsCheck)
        #expect(!rules(check: false, hasKey: true).showsCheck)
    }

    @Test func checkIsDisabledWhileACheckRuns() {
        #expect(rules(hasKey: true).canCheck)
        #expect(!rules(hasKey: true, busy: true).canCheck)
    }

    @Test func removeShowsOnlyWhenAKeyIsSaved() {
        #expect(rules(hasKey: true).showsRemove)
        #expect(!rules(hasKey: false).showsRemove)
    }

    @Test func promptSaysNewWhenAKeyIsSaved() {
        #expect(rules(hasKey: true).prompt == "Paste a new key")
        #expect(rules(hasKey: false).prompt == "Paste your key")
    }

    @Test func maskKeepsOnlyTheLastFourCharacters() {
        #expect(KeyScreenRules.mask("sk-ant-api03-abcdWXYZ") == "••••WXYZ")
    }

    @Test func maskOfAShortKeyRevealsNothing() {
        #expect(KeyScreenRules.mask("12345678") == "••••")
        #expect(KeyScreenRules.mask("") == "••••")
        #expect(KeyScreenRules.mask("123456789") == "••••6789")
    }

    @Test func maskIgnoresSurroundingWhitespace() {
        #expect(KeyScreenRules.mask("sk-ant-api03-abcdWXYZ\n") == "••••WXYZ")
    }
}

@Suite struct KeyScreenSpecTests {
    @Test func everyProviderNamesTheHostItsKeyGoesTo() {
        #expect(KeyScreenSpec.for(.anthropic).host == "api.anthropic.com")
        #expect(KeyScreenSpec.for(.provider(.openai)).host == "api.openai.com")
        #expect(KeyScreenSpec.for(.provider(.deepseek)).host == "api.deepseek.com")
        #expect(KeyScreenSpec.for(.provider(.openrouter)).host == "openrouter.ai")
        #expect(KeyScreenSpec.for(.braveSearch).host == "api.search.brave.com")
    }

    @Test func braveNeverSupportsACheckAndTheRestDo() {
        #expect(!KeyScreenSpec.for(.braveSearch).supportsCheck)
        for kind in [KeyScreenKind.anthropic, .provider(.openai), .provider(.deepseek), .provider(.openrouter)] {
            #expect(KeyScreenSpec.for(kind).supportsCheck)
        }
    }

    /// An app that edits itself has no chats, and nothing there is called the agent.
    @Test func aSelfEditingAppsWebSearchScreenIsWordedForIt() {
        let there = KeyScreenSpec.for(.braveSearch), here = KeyScreenSpec.for(.braveSearch, isForBuildingApps: false)
        #expect(here.title == there.title && here.host == there.host && here.keysURL == there.keysURL && !here.supportsCheck)
        #expect(here.footer.contains(here.host))
        for text in [here.footer, here.removeMessage] {
            #expect(text.contains("AI") && !text.contains("agent") && !text.contains("hat"), "\(text)")
        }
        #expect(there.footer == "Sent only to api.search.brave.com; without a key the agent can read pages but can't search.", "Appwright's is as it was")
        let off = KeyScreenSpec.for(.braveSearch, isForBuildingApps: false, offReason: "Off for now.")
        #expect(off.footer == "Sent only to api.search.brave.com. Off for now.")
        #expect(KeyScreenSpec.for(.anthropic, isForBuildingApps: false) == KeyScreenSpec.for(.anthropic))
    }

    @Test func everyKeyScreenHasATitleAndAGetAKeyLink() {
        for kind in [KeyScreenKind.anthropic, .provider(.openai), .provider(.deepseek), .provider(.openrouter), .braveSearch] {
            let spec = KeyScreenSpec.for(kind)
            #expect(!spec.title.isEmpty)
            #expect(spec.keysURL.scheme == "https")
        }
        #expect(KeyScreenSpec.for(.braveSearch).title == "Web Search")
        #expect(KeyScreenSpec.for(.anthropic).keysURL.absoluteString == "https://platform.claude.com/keys/api-keys")
    }
}
