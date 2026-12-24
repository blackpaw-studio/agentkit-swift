"""The code in AgentKitBuild's getting-started article has to be code the sample builds."""

import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
ARTICLE = ROOT / "Sources/AgentKitBuild/AgentKitBuild.docc/GettingStarted.md"
SAMPLE = ROOT / "Samples/BuildApp/Sources/BuildApp"


class GettingStartedTests(unittest.TestCase):
    def test_every_code_block_is_in_the_sample(self):
        sources = [file.read_text(encoding="utf-8") for file in sorted(SAMPLE.glob("*.swift"))]
        blocks = re.findall(r"```swift\n(.*?)```", ARTICLE.read_text(encoding="utf-8"), re.DOTALL)
        self.assertTrue(blocks, "the article has no Swift code")
        for block in blocks:
            with self.subTest(block.splitlines()[0]):
                self.assertTrue(any(block in source for source in sources),
                                "not in Samples/BuildApp; copy the sample's code into the article")


if __name__ == "__main__":
    unittest.main()
