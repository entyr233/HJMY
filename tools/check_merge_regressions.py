"""Compare a personal baseline with a worktree, a revision or a simulated merge."""
import argparse
from pathlib import Path
import re
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[1]
SCOPE = ("mtsk", "mtskWidgets", "WidgetShared", "mtskTests", "mtskUITests")

# Each marker is independent. Protect calls and user actions, not entire implementations.
# A marker is required only if the comparison baseline actually contains it.
PROTECTED = {
    "mtsk/Presentation/Sources/SiteManagerHeader.swift": (
        ("书源管理返回按钮", '"source.manager.back.button"'),
    ),
    "mtsk/Core/Speech/AudioPlaybackController.swift": (
        ("锁屏播放速率", "MPNowPlayingInfoPropertyPlaybackRate: NowPlayingRatePolicy.rate("),
        ("播放器实际状态", "isActuallyPlaying: isActuallyPlaying"),
    ),
    "mtsk/Core/Speech/ReadAloudSessionStore.swift": (
        ("中断结束同步锁屏", "else if self.phase == .playing { self.updateNowPlaying()"),
        ("重复播放命令同步锁屏", "guard phase != .playing else { updateNowPlaying()"),
    ),
    "mtskTests/Speech/QueueUnexpectedPauseRecoveryPolicyTests.swift": (
        ("锁屏播放状态测试", "func actuallyPlayingNeverPublishesPausedRate("),
        ("缓冲期间速率测试", "func bufferingWithPlaybackIntentKeepsRate("),
        ("锁屏暂停状态测试", "func pausedPublishesZeroRate("),
    ),
    "mtsk/Presentation/Root/BookshelfGroupManagerView.swift": (
        ("行内新建分组", '"bookshelf.groups.inlineAdd.input"'),
        ("分组左滑重命名", '"bookshelf.groups.rename.'),
        ("分组左滑删除", '"bookshelf.groups.delete.'),
        ("分组长按", ".contextMenu {"),
    ),
    "mtsk/App/RootView.swift": (
        ("首页右滑回退", "BookshelfDrawerPolicy.rightSwipeAction("),
        ("发现页菜单", "DiscoverHeaderMenu("),
        ("书源名称截断", "DiscoverHeaderPolicy.sourceLabel("),
    ),
    "mtsk/Presentation/Root/BookshelfHomePane.swift": (
        ("全库续读", "ShelfResumeBook.latest(online: viewModel.books, local: localLibrary.books,"),
    ),
    "mtsk/Presentation/Discover/DiscoverSourcePickerView.swift": (
        ("切源列表侧滑", ".swipeActions("),
        ("切源列表置顶", "next.setPinned("),
    ),
    "mtsk/Application/Services/LANReadingService.swift": (
        ("局域网阅读权限", "gate.allows(.lanReading)"),
    ),
    "mtsk/Core/LocalBooks/EPUBPublicationParser.swift": (
        ("EPUB 嵌套卷名", "volumeTitle: inheritedVolume"),
        ("EPUB 平铺分卷", "CatalogVolumeTitleParser.isFlatEPUBVolumePageTitle("),
    ),
    "mtsk/Presentation/Shared/CatalogChapterTableView.swift": (
        ("卷头折叠操作", "parent.onToggleVolume("),
    ),
    "mtsk/Application/UseCases/FetchChapterContentUseCase.swift": (
        ("重连后隔离旧正文", "requestGeneration == pathMonitor.currentGeneration"),
    ),
    "mtsk/Presentation/Reader/Engine/MTSKReadScrollContainer.swift": (
        ("滚动帧预热", "framePrewarmQueue.async"),
        ("半行位置恢复", "lineOffsetFraction: initialLineOffsetFraction"),
    ),
    "mtsk/Presentation/Reader/ReaderAutoReadSession.swift": (
        ("自动阅读目标章节", "chapterID == request.targetID"),
        ("自动阅读过期任务隔离", "self.waitingToken == token"),
    ),
    "mtsk/Application/Stores/ReaderStore.swift": (
        ("邻章补载重试", "recordFailedOperation(.loadAdjacentWindowChapter("),
    ),
    "mtsk/Infrastructure/Persistence/ICloudBackupStore.swift": (
        ("iCloud 上传确认", "ICloudBackupPackage.uploadPayloadNames("),
    ),
    "mtskTests/ReaderScrollModeTests.swift": (
        ("半行恢复测试", "func testSublineAndChapterHeaderRestoreAccuracy("),
    ),
    "mtskTests/NetworkReconnectRecoveryTests.swift": (
        ("重连隔离测试", "func testReconnectIsolatesInFlightAndPreventsStaleCacheOverwrite("),
    ),
    "mtskUITests/DiscoverBookDetailSmokeTests.swift": (
        ("书源设置单击测试", "func testDiscoverFirstMenuItemOpensSourceSettingsWithOneTap("),
    ),
}
for reader in (
    "Application/Stores/ReaderStore", "Application/ViewModels/AudioBookPlayerViewModel",
    "Application/ViewModels/VideoPlayerViewModel", "Presentation/Comic/ComicReaderViewModel",
    "Presentation/LocalBooks/LocalBookReaderView", "Presentation/LocalBooks/LocalComicReaderView",
):
    PROTECTED[f"mtsk/{reader}.swift"] = (
        *PROTECTED.get(f"mtsk/{reader}.swift", ()),
        ("实际阅读确认", "actualReadingGate.confirmActualReading("),
    )


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT).decode("utf-8")


def commit(ref):
    return git("rev-parse", "--verify", "--end-of-options", ref + "^{commit}").strip()


def raw_changes(*args):
    # With renames disabled each raw header is followed by exactly one NUL-delimited path.
    data = git(*args, "--raw", "--no-abbrev", "--no-renames", "-z", "--", *SCOPE)
    fields = iter(data.rstrip("\0").split("\0") if data else [])
    for header, path in zip(fields, fields, strict=True):
        _, _, before, after, status = header.split()
        yield path, before, after, status


SWIFT_TOKEN = re.compile(r'""".*?"""|"(?:\\.|[^"\\\n])*"|//[^\n]*|/\*.*?\*/', re.S)


def markers(path, source):
    # Keep string identifiers and ignore comments, including commented-out calls.
    code = SWIFT_TOKEN.sub(lambda m: " " if m[0].startswith("/") else m[0], source)
    compact = "".join(code.split())
    return {label: token for label, token in PROTECTED[path] if "".join(token.split()) in compact}


def check(base, target):
    changes = list(raw_changes("diff", base, *([target] if target else [])))
    history = set()
    if changes:
        for path, old, _, status in raw_changes("log", base, "--first-parent", "-n", "80", "--format="):
            if status == "M":
                history.add((path, old))
    errors = warnings = 0
    for path, old, new, status in changes:
        if status == "A":
            continue
        if status == "D":
            if path.endswith(".swift") or path.endswith(".imageset/Contents.json"):
                print(f"提醒 {path} 文件删除或迁移，请确认替代实现")
                warnings += 1
            current = ""
        elif path.endswith(".swift"):
            if not target:
                new = git("hash-object", "--", path).strip()
            if (path, new) in history:
                print(f"提醒 {path} 整个文件回到较早版本 {new[:10]}，请核实是否有意恢复")
                warnings += 1
            if path not in PROTECTED:
                continue
            current = git("cat-file", "blob", new) if target else (ROOT / path).read_text(encoding="utf-8")
        else:
            continue
        if path in PROTECTED:
            previous = markers(path, git("cat-file", "blob", old))
            present = markers(path, current)
            for label, token in previous.items():
                if label not in present:
                    print(f"错误 {path} 丢失「{label}」检查点 {token}")
                    errors += 1
    print(f"防回退检查：{len(changes)} 个变动路径，{errors} 个错误，{warnings} 个提醒")
    return int(errors > 0)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", default="HEAD", help="合并前的个人提交")
    targets = parser.add_mutually_exclusive_group()
    targets.add_argument("--target", help="已有合并结果的提交，默认检查工作区")
    targets.add_argument("--incoming", help="预演合入指定分支，要求 Git 2.38 以上")
    args = parser.parse_args()
    base = commit(args.base)
    target = commit(args.target) if args.target else None
    print(f"个人基线 {base}", flush=True)
    if args.incoming:
        incoming = commit(args.incoming)
        if base == commit("HEAD") and git("status", "--porcelain", "--", *SCOPE):
            sys.exit("应用或测试有未提交变更，预演无法覆盖这些内容。请先保留修改并使用干净的合并工作区。")
        print(f"预演合入 {incoming}，仅比较提交，不含本地未提交修改", flush=True)
        target = git("merge-tree", "--write-tree", base, incoming).strip()
    elif not target and git("ls-files", "--unmerged"):
        sys.exit("仍有未解决的 Git 冲突，无法检查合并结果")
    print(f"比较目标 {target or '工作区'}")
    return check(base, target)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except subprocess.CalledProcessError as exc:
        if exc.output:
            print(exc.output.decode("utf-8", errors="replace")[:2000], file=sys.stderr)
        sys.exit("无法完成防回退检查，请核对 Git 版本、提交和合并冲突。")
