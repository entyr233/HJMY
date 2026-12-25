"""Build-free unit tests for tools/run_pure_swift_tests.py and tools/pure_swift_tests.json."""
from pathlib import Path
import sys
import tempfile
import unittest


TOOLS = Path(__file__).resolve().parents[1]
ROOT = TOOLS.parent
sys.path.insert(0, str(TOOLS))
import run_pure_swift_tests as runner


class PureSwiftTestsManifestChecks(unittest.TestCase):
    def test_repo_manifest_is_valid_and_stages_cleanly(self):
        manifest = runner.load_manifest(runner.DEFAULT_MANIFEST)
        errors, stats = runner.validate_manifest(ROOT, manifest)
        self.assertEqual(errors, [], f"Manifest validation failed: {errors}")
        self.assertEqual(stats["source_count"], 5)
        self.assertEqual(stats["test_file_count"], 6)
        self.assertGreaterEqual(stats["test_case_count"], 30)

        with tempfile.TemporaryDirectory() as tmp:
            pkg_dir = runner.stage_package(ROOT, manifest, Path(tmp))
            pkg_swift = (pkg_dir / "Package.swift").read_text(encoding="utf-8")
            self.assertIn('name: "mtsk"', pkg_swift)
            self.assertIn('name: "mtskTests"', pkg_swift)
            for rel in manifest["sources"]:
                self.assertTrue((pkg_dir / "Sources" / "mtsk" / rel).is_file(), rel)
            for item in manifest["tests"]:
                self.assertTrue((pkg_dir / "Tests" / "mtskTests" / item["path"]).is_file(), item["path"])

    def test_framework_filter_stages_only_matching_tests(self):
        manifest = runner.load_manifest(runner.DEFAULT_MANIFEST)
        with tempfile.TemporaryDirectory() as tmp:
            xctest_dir = runner.stage_package(ROOT, manifest, Path(tmp) / "xc", framework="xctest")
            staged_xc = [p.name for p in (xctest_dir / "Tests" / "mtskTests").rglob("*.swift")]
            self.assertIn("AudioBookPlaybackStateMachineTests.swift", staged_xc)
            self.assertNotIn("SpeechCueHighlightTests.swift", staged_xc)

            st_dir = runner.stage_package(ROOT, manifest, Path(tmp) / "st", framework="swift-testing")
            staged_st = [p.name for p in (st_dir / "Tests" / "mtskTests").rglob("*.swift")]
            self.assertEqual(staged_st, ["SpeechCueHighlightTests.swift"])

    def test_portability_scanner_respects_apple_guards_and_blocks_leaks(self):
        guarded = """import Foundation
#if canImport(UIKit)
import UIKit
let s = String(localized: "仅 iOS 使用")
#endif
// import SwiftUI
/* import Combine */
let note = "import WebKit"
"""
        self.assertEqual(runner.find_portability_issues("a.swift", guarded), [])

        leaked = """import Foundation
import UIKit
#if canImport(UIKit)
import SwiftUI
#else
import Combine
#endif
let msg = String(localized: "跨平台漏网")
"""
        issues = runner.find_portability_issues("b.swift", leaked)
        self.assertEqual(len(issues), 3, issues)
        self.assertTrue(any("UIKit" in item for item in issues))
        self.assertTrue(any("Combine" in item for item in issues))
        self.assertTrue(any("String(localized:)" in item for item in issues))

    def test_manifest_rejects_missing_duplicate_and_escaping_paths(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "mtsk").mkdir()
            (root / "mtskTests").mkdir()
            (root / "mtsk" / "A.swift").write_text("import Foundation\n", encoding="utf-8")
            (root / "mtskTests" / "ATests.swift").write_text(
                "import XCTest\nfinal class ATests: XCTestCase { func testOne() {} }\n",
                encoding="utf-8",
            )
            bad_manifest = {
                "sources": ["mtsk/A.swift", "mtsk/A.swift", "../outside.swift", "mtsk/Missing.swift"],
                "tests": [{"path": "mtskTests/ATests.swift", "framework": "xctest"}],
            }
            errors, _ = runner.validate_manifest(root, bad_manifest)
            self.assertTrue(any("重复" in e for e in errors), errors)
            self.assertTrue(any("越界" in e for e in errors), errors)
            self.assertTrue(any("找不到源文件" in e for e in errors), errors)

    def test_windows_sdkroot_discovers_toolchain_and_runtime(self):
        if sys.platform != "win32":
            self.skipTest("Windows SDKROOT discovery test")
        with tempfile.TemporaryDirectory() as tmp:
            swift_root = Path(tmp) / "swift" / "6.4.4"
            sdk = swift_root / "Platforms" / "Windows.platform" / "Developer" / "SDKs" / "Windows.sdk"
            versioned_bin = swift_root / "Toolchains" / "6.4.4+NoAsserts" / "usr" / "bin"
            junction_bin = swift_root / "Toolchains" / "usr" / "bin"
            rt_bin = swift_root / "Runtimes" / "usr" / "bin"
            sdk.mkdir(parents=True)
            versioned_bin.mkdir(parents=True)
            junction_bin.mkdir(parents=True)
            rt_bin.mkdir(parents=True)
            versioned_swift = versioned_bin / "swift.exe"
            versioned_swift.write_text("", encoding="utf-8")
            (junction_bin / "swift.exe").write_text("", encoding="utf-8")

            found, env = runner.discover_swift(env={"SDKROOT": str(sdk), "PATH": ""})
            self.assertEqual(found, versioned_swift.resolve())
            self.assertTrue(runner.needs_native_build_system(found))
            self.assertIn(str(versioned_bin.resolve()), env["PATH"])
            self.assertIn(str(rt_bin.resolve()), env["PATH"])


    def test_discover_swift_preserves_symlink_basename_for_swift_driver(self):
        with tempfile.TemporaryDirectory() as tmp:
            bin_dir = Path(tmp) / "bin"
            bin_dir.mkdir()
            driver = bin_dir / "swift-driver"
            driver.write_text("", encoding="utf-8")
            swift_link = bin_dir / "swift"
            try:
                swift_link.symlink_to(driver)
            except OSError:
                self.skipTest("Platform does not allow creating symlinks")
            found, _ = runner.discover_swift(explicit_swift=str(swift_link), env={"PATH": ""})
            self.assertEqual(found.name, "swift")


if __name__ == "__main__":
    unittest.main()
