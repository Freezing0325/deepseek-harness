# A9 归档：OpenCode 网关空 body 400 归类为上下文超限

**状态：已归档，不在活动分支上生效（2026-12-24）。**

- 归档分支：`archive/a9-empty-body-400`（本地 + fork；fork 地址 `https://github.com/Freezing0325/deepseek-harness/tree/archive/a9-empty-body-400`）
- 归档提交：`a86087751ba8b91b29e834b3151d487054b57a48`（基于官方 `0.3.0-rc.4` 提交 `39ff902753`）
- 活动分支 `my-custom-020` 的 `packages/`、`apps/`、`vendor/` 与官方 `39ff902753` 完全一致，不再携带此补丁。

## 解决什么问题

用户走 OpenCode 路由时，网关会对超过上下文窗口的流式请求返回 HTTP 400 且响应体为空。SDK 只能生成错误文本 `400 status code (no body)`；dsh 原有 `classifyPiAiError` 把它当普通 400（不可恢复的请求错误），回合直接结束，没机会触发上下文压缩后重试。

## 改法（两处）

1. `packages/llm/llm-pi-ai/src/stream.ts` 的 `classifyPiAiError`，在判断 401/403 之前加：

```ts
if (/\b400\b/.test(statusSource) && /status code\s*\(\s*no body\s*\)/i.test(message)) {
  return CONTEXT_WINDOW_EXCEEDED_CODE
}
```

2. `packages/llm/llm-pi-ai/tests/convert.spec.ts` 的 `mapStopReason / mapUsage` 用例中加断言：`errorMessage: '400 status code (no body)'` 映射到 `{ kind: 'error', failure: { code: CONTEXT_WINDOW_EXCEEDED_CODE } }`。

当时验证：该 spec 文件在 rc.4 源码上 127 项全部通过。

## 恢复 / 查看

```powershell
git show archive/a9-empty-body-400          # 看原始提交和完整 diff
git show archive/a9-empty-body-400 --stat
git cherry-pick archive/a9-empty-body-400   # 临时/重新启用（需要重新构建）
```

如果以后重新启用，注意它又会成为源码提交，每次上游更新可能需要 rebase；若出现冲突或上游已自行修复同类问题，不要强行保留。上游若在 `classifyPiAiError` 或等价分类处已把 `no body` 的 400 当上下文超限，删除恢复提交并停用归档分支即可。

## 为什么不是 `.patch` 文件

唯一真相是该归档分支上的 git 提交；这份文档只记录背景、位置和操作方式，不保存可应用的第二份 diff 副本，避免三份真相漂移。
