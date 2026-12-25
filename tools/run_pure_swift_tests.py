"""Stage and run pure-Foundation mtskTests suites via an ephemeral SwiftPM package.

Supports two distinct modes:
- Build-free validation (`--check-manifest` / `--list`): audits manifest paths,
  unguarded Apple-only imports/APIs, and Package.swift staging without invoking swiftc.
- Test execution (default): compiles and runs `swift test` in an isolated temporary
  directory (Windows Scoop Swift, Linux, or macOS) without altering mtsk.xcodeproj.
"""
from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[1]
DEFAULT_MANIFEST = ROOT / "tools" / "pure_swift_tests.json"

APPLE_ONLY_IMPORTS = frozenset({
    "Accelerate", "AppIntents", "AudioToolbox", "AVFAudio", "AVFoundation",
    "BackgroundTasks", "CFNetwork", "CloudKit", "Combine", "CommonCrypto",
    "Compression", "CoreFoundation", "CoreGraphics", "CoreImage", "CoreLocation",
    "CoreMedia", "CoreServices", "CoreSpotlight", "CoreText", "CryptoKit",
    "Darwin", "DeviceActivity", "GRDB", "ImageIO", "Intents", "JavaScriptCore",
    "LibArchiveKit", "LocalAuthentication", "MapKit", "MediaPlayer",
    "MediaToolbox", "MessageUI", "Metal", "MetricKit", "NaturalLanguage",
    "Network", "ObjectiveC", "os", "OSLog", "PDFKit", "Photos", "QuartzCore",
    "SafariServices", "Security", "Speech", "SQLite3", "StoreKit", "SwiftSoup",
    "SwiftUI", "SystemConfiguration", "UIKit", "UniformTypeIdentifiers",
    "UserNotifications", "Vision", "WebKit", "WidgetKit", "ZIPFoundation",
})

APPLE_ONLY_API_PATTERNS = (
    ("String(localized:)", re.compile(r"\bString\s*\(\s*localized\s*:")),
    ("NSLocalizedString", re.compile(r"\bNSLocalizedString\s*\(")),
)

IMPORT_RE = re.compile(
    r"^\s*(?:@preconcurrency\s+)?(?:@testable\s+)?import\s+"
    r"(?:(?:typealias|struct|class|enum|protocol|let|var|func)\s+)?"
    r"([A-Za-z_][A-Za-z0-9_]*)\b"
)
XCTEST_FUNC_RE = re.compile(r"\bfunc\s+test[A-Za-z0-9_]*\s*\(")
SWIFT_TESTING_ATTR_RE = re.compile(r"@Test(?:\s*\(|\s+func\b)")


def strip_comments_and_strings(source: str) -> str:
    """Replace Swift comments and string literals with spaces while preserving line numbers."""
    out: list[str] = []
    i = 0
    n = len(source)
    while i < n:
        ch = source[i]
        nxt = source[i + 1] if i + 1 < n else ""
        if ch == "/" and nxt == "/":
            while i < n and source[i] != "\n":
                out.append(" ")
                i += 1
        elif ch == "/" and nxt == "*":
            depth = 1
            out.append("  ")
            i += 2
            while i < n and depth > 0:
                if source[i] == "/" and i + 1 < n and source[i + 1] == "*":
                    depth += 1
                    out.append("  ")
                    i += 2
                elif source[i] == "*" and i + 1 < n and source[i + 1] == "/":
                    depth -= 1
                    out.append("  ")
                    i += 2
                else:
                    out.append("\n" if source[i] == "\n" else " ")
                    i += 1
        elif ch == '"':
            if source[i:i + 3] == '"""':
                out.append("   ")
                i += 3
                while i < n:
                    if source[i] == "\\" and i + 1 < n:
                        out.append("  ")
                        i += 2
                    elif source[i:i + 3] == '"""':
                        out.append("   ")
                        i += 3
                        break
                    else:
                        out.append("\n" if source[i] == "\n" else " ")
                        i += 1
            else:
                out.append(" ")
                i += 1
                while i < n and source[i] != "\n":
                    if source[i] == "\\" and i + 1 < n:
                        out.append("  ")
                        i += 2
                    elif source[i] == '"':
                        out.append(" ")
                        i += 1
                        break
                    else:
                        out.append(" ")
                        i += 1
        else:
            out.append(ch)
            i += 1
    return "".join(out)


def _is_apple_guard(condition: str) -> bool:
    """Return True when a #if condition excludes non-Apple platforms."""
    cond = condition.strip()
    if cond.startswith("!"):
        return False
    return bool(
        re.search(r"\bcanImport\s*\(\s*(?:UIKit|SwiftUI|Darwin|AppKit|WatchKit|AVFoundation|Combine|CoreGraphics|WebKit|CloudKit|StoreKit|CryptoKit|os|OSLog)\s*\)", cond)
        or re.search(r"\bos\s*\(\s*(?:iOS|macOS|tvOS|watchOS|visionOS)\s*\)", cond)
    )


def find_portability_issues(rel_path: str, source: str) -> list[str]:
    """Return list of portability violations in Swift source outside Apple-only #if guards."""
    cleaned = strip_comments_and_strings(source)
    issues: list[str] = []
    # Stack entries: True if current branch is guarded away on non-Apple platforms.
    guard_stack: list[bool] = []
    for lineno, line in enumerate(cleaned.splitlines(), start=1):
        stripped = line.strip()
        if stripped.startswith("#if"):
            guard_stack.append(_is_apple_guard(stripped[3:]))
            continue
        if stripped.startswith("#elseif"):
            if guard_stack:
                guard_stack[-1] = _is_apple_guard(stripped[7:])
            continue
        if stripped.startswith("#else"):
            if guard_stack:
                guard_stack[-1] = False
            continue
        if stripped.startswith("#endif"):
            if guard_stack:
                guard_stack.pop()
            continue
        if any(guard_stack):
            continue

        match = IMPORT_RE.match(line)
        if match:
            module = match.group(1)
            if module in APPLE_ONLY_IMPORTS:
                issues.append(f"{rel_path}:{lineno}: unguarded Apple/external import `{module}`")
        for label, pattern in APPLE_ONLY_API_PATTERNS:
            if pattern.search(line):
                issues.append(f"{rel_path}:{lineno}: Apple-only API `{label}` outside guard")
    return issues


def count_test_cases(source: str, framework: str) -> int:
    cleaned = strip_comments_and_strings(source)
    if framework == "swift-testing":
        return len(SWIFT_TESTING_ATTR_RE.findall(cleaned))
    return len(XCTEST_FUNC_RE.findall(cleaned))


def load_manifest(path: Path) -> dict:
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except OSError as exc:
        raise ValueError(f"无法读取清单 {path}: {exc}") from exc
    except json.JSONDecodeError as exc:
        raise ValueError(f"清单 JSON 格式无效 {path}: {exc}") from exc
    if not isinstance(data, dict):
        raise ValueError("清单根节点必须是 JSON 对象")
    return data


def _resolve_repo_file(root: Path, rel_path: str) -> Path:
    if not isinstance(rel_path, str) or not rel_path.strip():
        raise ValueError("文件路径不能为空")
    if Path(rel_path).is_absolute() or "\\" in rel_path:
        raise ValueError(f"路径必须使用相对 POSIX 格式: {rel_path}")
    resolved_root = root.resolve()
    resolved_file = (resolved_root / rel_path).resolve()
    try:
        resolved_file.relative_to(resolved_root)
    except ValueError as exc:
        raise ValueError(f"路径越界（超出仓库根目录）: {rel_path}") from exc
    return resolved_file


def validate_manifest(root: Path, manifest: dict) -> tuple[list[str], dict]:
    """Validate manifest entries and return (errors, stats)."""
    errors: list[str] = []
    sources = manifest.get("sources")
    tests = manifest.get("tests")
    if not isinstance(sources, list) or not sources:
        return (["清单缺少非空 sources 列表"], {})
    if not isinstance(tests, list) or not tests:
        return (["清单缺少非空 tests 列表"], {})

    seen_sources: set[str] = set()
    for rel in sources:
        if not isinstance(rel, str):
            errors.append(f"sources 项必须是字符串: {rel!r}")
            continue
        if rel in seen_sources:
            errors.append(f"sources 存在重复路径: {rel}")
            continue
        seen_sources.add(rel)
        try:
            file_path = _resolve_repo_file(root, rel)
        except ValueError as exc:
            errors.append(str(exc))
            continue
        if not file_path.is_file():
            errors.append(f"找不到源文件: {rel}")
            continue
        errors.extend(find_portability_issues(rel, file_path.read_text(encoding="utf-8")))

    seen_tests: set[str] = set()
    test_details: list[dict] = []
    total_cases = 0
    for entry in tests:
        if not isinstance(entry, dict):
            errors.append(f"tests 项必须是对象: {entry!r}")
            continue
        rel = entry.get("path")
        framework = entry.get("framework")
        if framework not in ("xctest", "swift-testing"):
            errors.append(f"测试框架必须是 xctest 或 swift-testing: {rel!r} ({framework!r})")
            continue
        if not isinstance(rel, str) or rel in seen_tests:
            errors.append(f"tests 路径无效或重复: {rel!r}")
            continue
        seen_tests.add(rel)
        try:
            file_path = _resolve_repo_file(root, rel)
        except ValueError as exc:
            errors.append(str(exc))
            continue
        if not file_path.is_file():
            errors.append(f"找不到测试文件: {rel}")
            continue
        text = file_path.read_text(encoding="utf-8")
        errors.extend(find_portability_issues(rel, text))
        cases = count_test_cases(text, framework)
        if cases == 0:
            errors.append(f"{rel}: 未发现 {framework} 测试用例")
        total_cases += cases
        test_details.append({"path": rel, "framework": framework, "cases": cases})

    stats = {
        "source_count": len(seen_sources),
        "test_file_count": len(test_details),
        "test_case_count": total_cases,
        "tests": test_details,
    }
    return errors, stats


def render_package_swift(manifest: dict) -> str:
    tools_version = manifest.get("swiftToolsVersion", "5.10")
    module_name = manifest.get("moduleName", "mtsk")
    test_target = manifest.get("testTargetName", "mtskTests")
    return f"""// swift-tools-version: {tools_version}
import PackageDescription

let package = Package(
    name: "mtskPureSwiftTests",
    products: [
        .library(name: "{module_name}", targets: ["{module_name}"]),
    ],
    targets: [
        .target(
            name: "{module_name}",
            path: "Sources/{module_name}"
        ),
        .testTarget(
            name: "{test_target}",
            dependencies: ["{module_name}"],
            path: "Tests/{test_target}"
        ),
    ]
)
"""


def stage_package(root: Path, manifest: dict, dest_dir: Path, framework: str = "all") -> Path:
    """Materialize an isolated SwiftPM package in dest_dir without touching repo files."""
    module_name = manifest.get("moduleName", "mtsk")
    test_target = manifest.get("testTargetName", "mtskTests")
    sources_dir = dest_dir / "Sources" / module_name
    tests_dir = dest_dir / "Tests" / test_target
    if sources_dir.exists():
        shutil.rmtree(sources_dir)
    if tests_dir.exists():
        shutil.rmtree(tests_dir)
    sources_dir.mkdir(parents=True, exist_ok=True)
    tests_dir.mkdir(parents=True, exist_ok=True)

    (dest_dir / "Package.swift").write_text(render_package_swift(manifest), encoding="utf-8")

    for rel in manifest["sources"]:
        src = _resolve_repo_file(root, rel)
        dst = sources_dir / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(src, dst)

    selected = [
        entry for entry in manifest["tests"]
        if framework == "all" or entry["framework"] == framework
    ]
    if not selected:
        raise ValueError(f"框架过滤 `{framework}` 后没有可运行的测试文件")
    for entry in selected:
        rel = entry["path"]
        src = _resolve_repo_file(root, rel)
        dst = tests_dir / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(src, dst)
    return dest_dir


def _windows_toolchain_candidates(swift_root: Path) -> list[Path]:
    """Prefer real versioned Toolchains/<ver>/usr/bin/swift.exe over Scoop's Toolchains/usr junction."""
    found: list[Path] = []
    tc_dir = swift_root / "Toolchains"
    if tc_dir.is_dir():
        for child in sorted(tc_dir.iterdir(), reverse=True):
            if child.name.lower() == "usr":
                continue
            exe = child / "usr" / "bin" / "swift.exe"
            if exe.is_file():
                found.append(exe)
        junction_exe = tc_dir / "usr" / "bin" / "swift.exe"
        if junction_exe.is_file():
            found.append(junction_exe)
    return found


def needs_native_build_system(swift_bin: Path) -> bool:
    """Detect Windows Scoop Swift layout where Toolchains/usr breaks Swift 6.4 SwiftBuild discovery."""
    if os.name != "nt":
        return False
    for parent in swift_bin.parents:
        if parent.name.lower() == "toolchains":
            return (parent / "usr").exists()
    return False


def discover_swift(explicit_swift: str | None = None, env: dict[str, str] | None = None) -> tuple[Path, dict[str, str]]:
    """Locate the swift executable and return (swift_path, augmented_env)."""
    merged_env = dict(os.environ if env is None else env)
    candidates: list[Path] = []
    if explicit_swift:
        candidates.append(Path(explicit_swift))
    elif merged_env.get("SWIFT_BIN"):
        candidates.append(Path(merged_env["SWIFT_BIN"]))

    which = shutil.which("swift", path=merged_env.get("PATH"))
    if which:
        candidates.append(Path(which))

    if os.name == "nt":
        sdkroot = merged_env.get("SDKROOT", "")
        if sdkroot:
            sdk_path = Path(sdkroot)
            for parent in [sdk_path, *sdk_path.parents]:
                tc_hits = _windows_toolchain_candidates(parent)
                if tc_hits:
                    candidates.extend(tc_hits)
                    break
        for scoop_root in (
            Path(merged_env.get("SCOOP", "")) if merged_env.get("SCOOP") else None,
            Path.home() / "scoop",
            Path("D:/Software/Scoop"),
        ):
            if scoop_root:
                candidates.extend(_windows_toolchain_candidates(scoop_root / "apps" / "swift" / "current"))
        local_app_data = merged_env.get("LOCALAPPDATA")
        if local_app_data:
            tc_root = Path(local_app_data) / "Programs" / "Swift" / "Toolchains"
            if tc_root.is_dir():
                for found in sorted(tc_root.glob("*/usr/bin/swift.exe"), reverse=True):
                    candidates.append(found)

    for candidate in candidates:
        if candidate.is_file():
            # Preserve argv[0] basename: on Linux /usr/bin/swift symlinks to swift-driver,
            # which rejects being invoked as "swift-driver".
            resolved = candidate.resolve()
            swift_exec = resolved if resolved.name.lower() == candidate.name.lower() else candidate.absolute()
            extra_bins = [str(swift_exec.parent)]
            if os.name == "nt":
                # Scoop/Windows Swift places DLLs in <swift_root>/Runtimes/usr/bin.
                for parent in resolved.parents:
                    runtime_bin = parent / "Runtimes" / "usr" / "bin"
                    if runtime_bin.is_dir():
                        extra_bins.append(str(runtime_bin))
                        break
            existing_path = merged_env.get("PATH", "")
            merged_env["PATH"] = os.pathsep.join([*extra_bins, existing_path]) if existing_path else os.pathsep.join(extra_bins)
            return swift_exec, merged_env

    raise FileNotFoundError(
        "未找到 swift 可执行文件。请安装 Swift 6.0+ 或通过 --swift / SWIFT_BIN 指定路径。"
    )


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--manifest", type=Path, default=DEFAULT_MANIFEST, help="纯 Foundation 测试清单路径")
    parser.add_argument("--check-manifest", action="store_true", help="只做免构建清单校验与暂存布局验证（不调用 swiftc）")
    parser.add_argument("--list", action="store_true", help="列出清单中的纯 Foundation 源文件与测试套件（不编译）")
    parser.add_argument("--framework", choices=("all", "xctest", "swift-testing"), default="all", help="筛选测试框架")
    parser.add_argument("--filter", default="", help="传递给 swift test --filter 的过滤正则")
    parser.add_argument("--swift", default=None, help="显式指定 swift 可执行文件路径")
    parser.add_argument(
        "--build-system",
        choices=("auto", "native", "swiftbuild"),
        default="auto",
        help="SwiftPM 构建后端（默认 auto：在 Windows Scoop 布局自动回退 native）",
    )
    parser.add_argument("--work-dir", type=Path, default=None, help="暂存 SwiftPM 包的目录（默认临时目录）")
    parser.add_argument("--keep-workdir", action="store_true", help="执行结束后保留临时 SwiftPM 目录便于排查")
    args = parser.parse_args(argv)

    try:
        manifest = load_manifest(args.manifest)
    except ValueError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1

    errors, stats = validate_manifest(ROOT, manifest)
    if errors:
        for err in errors:
            print(f"error: {err}", file=sys.stderr)
        return 1

    if args.list:
        print(f"Sources ({stats['source_count']}):")
        for rel in manifest["sources"]:
            print(f"  - {rel}")
        print(f"Tests ({stats['test_file_count']} files, {stats['test_case_count']} cases):")
        for item in stats["tests"]:
            print(f"  - [{item['framework']}] {item['path']} ({item['cases']} cases)")
        return 0

    if args.check_manifest:
        with tempfile.TemporaryDirectory(prefix="mtsk-pure-swift-check-") as tmp:
            stage_package(ROOT, manifest, Path(tmp), framework=args.framework)
        print(
            f"纯 Foundation 测试清单校验通过：{stats['source_count']} 个源文件，"
            f"{stats['test_file_count']} 个测试文件（共 {stats['test_case_count']} 个用例）。未编译 Swift。"
        )
        return 0

    try:
        swift_bin, run_env = discover_swift(args.swift)
    except FileNotFoundError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1

    created_temp = args.work_dir is None
    work_dir = Path(tempfile.mkdtemp(prefix="mtsk-pure-swift-tests-")) if created_temp else args.work_dir
    try:
        stage_package(ROOT, manifest, work_dir, framework=args.framework)
        cmd = [str(swift_bin), "test"]
        if args.build_system == "native" or (args.build_system == "auto" and needs_native_build_system(swift_bin)):
            cmd.extend(["--build-system", "native"])
        elif args.build_system == "swiftbuild":
            cmd.extend(["--build-system", "swiftbuild"])
        if args.filter:
            cmd.extend(["--filter", args.filter])
        print(f"Running ({stats['test_file_count']} files / {stats['test_case_count']} cases): {' '.join(cmd)}", flush=True)
        result = subprocess.run(cmd, cwd=work_dir, env=run_env)
        return result.returncode
    finally:
        if created_temp and not args.keep_workdir:
            shutil.rmtree(work_dir, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
