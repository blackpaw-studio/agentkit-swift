"""Tests for the build-product half of scripts/check-chat-only.sh."""

import pathlib
import subprocess
import tempfile
import unittest

SCRIPT = pathlib.Path(__file__).resolve().parents[1] / "check-chat-only.sh"
CHAT = ("arm64/debug/Modules/AgentKit.swiftmodule", "arm64/debug/Modules/AgentKitUI.swiftmodule")


class BuildProductTests(unittest.TestCase):
    def check(self, *products):
        with tempfile.TemporaryDirectory() as scratch:
            for product in products:
                path = pathlib.Path(scratch, product)
                path.parent.mkdir(parents=True, exist_ok=True)
                path.touch()
            return subprocess.run(["bash", str(SCRIPT), "--no-build", "--scratch", scratch],
                                  capture_output=True, text=True)

    def test_passes_when_only_the_chat_products_were_built(self):
        result = self.check(*CHAT)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_fails_on_any_product_of_the_build_targets(self):
        products = (
            "arm64/debug/AgentKitBuild.build/File.swift.o",
            "arm64/debug/Modules/AgentKitBuild.swiftmodule",
            "arm64/debug/AgentKit_AgentKitBuild.bundle/index.json",
            "arm64/debug/AgentKitGuestCapture.build/capture.c.o",
            "out/Products/Debug/libAgentKitGuestCapture.a",
        )
        for product in products:
            with self.subTest(product):
                result = self.check(*CHAT, product)
                self.assertEqual(result.returncode, 1, result.stderr)
                self.assertIn("AgentKit", result.stderr)

    def test_fails_when_there_is_no_chat_build_to_judge(self):
        for products in ((), CHAT[:1]):
            with self.subTest(products):
                self.assertEqual(self.check(*products).returncode, 1)


if __name__ == "__main__":
    unittest.main()
