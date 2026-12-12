# 仓库维护

## 本机官方模型配置

官方构建的维护者可在 `Config/OfficialSpeech.local.xcconfig` 设置 `MTSK_OFFICIAL_SPEECH_CONFIG_URL`。使用 Xcode 的可选 include，文件已加入 Git 忽略规则。XCConfig 会把连续的两个斜杠解析为注释，配置示例如下。

```xcconfig
MTSK_URL_SLASH = /
MTSK_OFFICIAL_SPEECH_CONFIG_URL = https:$(MTSK_URL_SLASH)$(MTSK_URL_SLASH)speech.example/config
```

请将真实配置保存在本机并限制文件访问。公开源码构建可以省略这个文件。构建会将配置值写入应用包的 Info.plist，需要公开分发的构建应按要公开的服务地址配置。

## main 合并

所有改动都要通过 PR 合并到 `main`，包括维护者自己的改动。只有 `cloudmantou` 可以执行合并。GitHub 的批准票数设为 0，`CODEOWNERS` 用于指派审阅者。合并前须解决所有讨论，分支须包含最新的 `main`，且当前提交的 `local-audit/owner` 必须通过。强制推送和删除均被禁止。

这些要求由 [所有者合并规则](../.github/rulesets/main-owner.json)和 [本地审计规则](../.github/rulesets/main-audit.json)共同执行。

1. 在本机检出 PR，核对目标分支和完整提交号，审阅改动并运行适用测试。
2. 维护者确认后，将草稿标为可供审阅。若 PR 的提交或 `main` 基线已变更，先更新分支并重新审计。
3. 由 `cloudmantou` 在本机运行下方命令，输入已审计的完整提交号登记状态。合并前再次核对 PR 的最新提交。

```sh
(
  set -e
  printf 'PR 编号 '
  read -r pr_number
  test -z "$(git status --porcelain)"
  git fetch https://github.com/cloudmantou/mtsk-open-source.git refs/heads/main
  audit_head=$(git rev-parse HEAD)
  remote_head=$(gh pr view "$pr_number" --repo cloudmantou/mtsk-open-source \
    --json headRefOid,baseRefName,state,isDraft \
    --jq 'select(.baseRefName == "main" and .state == "OPEN" and .isDraft == false) | .headRefOid')
  test "$(gh api user --jq .login)" = cloudmantou
  test "$audit_head" = "$remote_head"
  git merge-base --is-ancestor FETCH_HEAD "$audit_head"
  printf '本地已审计提交 %s，输入该提交完整 SHA 确认登记 ' "$audit_head"
  read -r confirmed
  test "$confirmed" = "$audit_head"
  gh api --method POST "repos/cloudmantou/mtsk-open-source/statuses/$audit_head" \
    -f state=success -f context=local-audit/owner -f description='Maintainer completed local code audit'
)
```

GitHub 检查当前提交的状态，实际审计由维护者在本机完成。有写入权限的账号或集成也可以提交同名状态，新增写入权限时应复核状态来源。
