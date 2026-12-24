# dsh 本地仓库 git 与更新指南

这份指南面向不熟悉 git 的你，只讲 `D:\Code\deepseek-harness` 这一个仓库的日常操作。

## 一、先记住现状（2026-12-24 起）

- `origin` = 官方 `deepseek-ai/deepseek-harness`；`mine` = 你的 fork `Freezing0325/deepseek-harness`。
- 唯一工作分支：`my-custom-020`（名字是历史遗留，仍是 fork 默认分支）。
- **运行时源码完全跟官方**：分支基点 = 官方 master 上版本为 `0.3.0-rc.4` 的提交 `39ff902753`，`packages/`、`apps/`、`vendor/` 相对它零改动。
- 分支上只剩四条**本地工具/文档**提交（`local/` 脚本、`GIT-GUIDE.md`、配套文档）。它们不改变 dsh 行为，重放时不容易冲突。
- **A9 已从活动分支摘除，归档在 `archive/a9-empty-body-400`**（同时推到 fork）。它只是记录，不再参与每次更新；说明、原始 diff 与恢复命令见 `local/A9-empty-body-400.md`。如果以后上游自己修好同类问题，这个归档直接作废即可。
- 2026-12-24 当前版本：`0.3.0-rc.4`（npm `latest`）。`next` 是 rc.5，`alpha` 是 0.4.0-alpha.1。

## 二、git 能自动合并定制吗？

能，但只保证“无冲突时自动”：

- `git rebase <新上游>` 会逐个重放本地提交，三方合并是 git 自动做的。上次 rc.2 → rc.5/rc.4 的 A9 补丁就是**没手动解冲突、自动重放成功**的；但上游如果改了同一段代码，仍会报冲突并停下，或者补丁被判定已合入而丢弃。
- 普通 `git pull` 只是 fetch+merge；带本地提交时分支会分叉，不适合保持线性历史。这里统一由更新脚本做 `git rebase`。
- 插件版本、profile 配置、凭据不在 git 里，git 本来就管不到。插件由脚本自动处理（见下）。

所以现在把唯一会碰运行时代码的 A9 移出活动分支：**以后源码走官方，git 只管本地工具/文档，更新脚本负责插件与构建**。

## 三、以后更新：一个入口，无需附加开关

**必须在 dsh 之外的终端运行**（新开 PowerShell / cmd，或 Explorer 里双击 `update-dsh.cmd`）。不要在正在运行的 TUI 会话里跑：安装依赖会抽掉它自己的 `node_modules`。

```powershell
cd D:\Code\deepseek-harness
.\update-dsh.cmd -Check          # 只读：目标版本、当前状态、插件兼容性预览
.\update-dsh.cmd                 # 真正更新（默认 npm latest）
.\update-dsh.cmd -Yes            # 不等待 5 秒关闭倒计时（计划任务/无人值守）
```

直接双击 `update-dsh.cmd` 也可以。脚本按顺序做：

1. 检查不是在 dsh 会话内、工作树干净、没有未完成的 git 操作；
2. `git fetch origin --tags` / `git fetch mine`；
3. 按 npm dist-tag 取目标版本，在 `origin/master` 上找 `package.json` 版本等于它的最新提交（不直接切 release tag，避免丢掉主线修复）；
4. 校验 Node 和 pnpm 满足目标要求；
5. **插件兼容性处理（无需人工确认）**：
   - 普通第三方 bundle 若不接受目标运行时，自动从该 profile 的 `dsh.profile.bundles` 禁用，备份原 `package.json`，在控制台与 `~/.dsh/plugin-autodisable.log` 告知；
   - `@deepseek-harness-tui/dsh-tui` 是当前界面本体，不能禁用后还显示界面：脚本自动写精确版本的 `compatibility.json` 豁免并**尝试加载**，同时明确告知风险；
6. 建备份分支 `backup/pre-update-<时间>`，只把本地工具/文档提交 rebase 到目标；冲突时自动 `git rebase --abort` 回退并打印冲突文件；
7. 关闭使用这棵树的 dsh 进程（TUI/web），`pnpm install --frozen-lockfile` → `pnpm run clean` → `pnpm run build`（**可能几十分钟，本次 rc.4 实测约 60 分钟**）；
8. 同步 `web` 的 `@deepseek-ai/dsh-settings` 钉定与 `pnpm-workspace.yaml` 豁免项，重装两个 profile 的插件并对齐全局 TUI；
9. 跑 `local\doctor.ps1` 体检；有 FAIL 就停下不重启；
10. 安全时 `git push --force-with-lease mine my-custom-020`；最后新开 dsh 窗口。

### 参数

| 参数 | 作用 |
|---|---|
| `-Check` | 只读检查，可在 dsh 内运行 |
| `-Channel latest|next|alpha` | 选 npm dist-tag，默认 `latest` |
| `-Version 0.3.0-rc.5` | 指定精确版本 |
| `-Yes` | 跳过关闭进程的 5 秒等待 |
| `-NoPush` | 不推 fork |
| `-NoRestart` | 更新完不自动开新窗口 |

旧命令里的 `-AllowIncompatiblePlugins` 仍被接受，但已无作用（自动策略已是默认）。

## 四、插件出错时 dsh 自己会做什么？

官方启动机制已经分层处理（源码：`app-boot`）：

- **声明不兼容的普通插件行**：启动预检直接标成 disabled，打印 `disabling profile plugin ...`，其余继续启动。
- **声明不兼容的 bundle**：跳过该 bundle，打印 `skipping profile bundle ...`，其余继续。
- **非必需插件运行时激活/导入失败**：启动审计打印 `warning: N entries did not activate`，失败插件保持未激活，兄弟插件继续；不会因为一个可选 UI/工具插件挂掉就整棵树退出。
- **核心必需插件失败**：才中止启动并保存完整诊断到 `~/.dsh/logs/startup-*.log`——缺了核心服务没有可用的 dsh，不能假装正常。
- **TUI 进程异常退出**：`dsh-tui` 有 read-only 的 `safe` 安全模式与 `deepseek tui`（内置 rescue）。它不会自动删除坏插件。

脚本额外补的是“更新时”的自动降级：不兼容的可选插件先禁用再继续，不等你手动确认。TUI 界面本体是唯一例外（禁用就没有界面），所以对它采用“豁免后尝试启动 + 明确告知”。如果升级到新版本后新 TUI 仍然异常，先 `deepseek web` 用官方 Web 界面，或告诉我用备份分支回退/等 TUI 更新。

## 五、失败与回滚

- rebase 冲突：脚本已经 abort，旧分支与工作树未变；冲突文件名已打印。拿不准就把输出交给助手。
- 构建失败：脚本停在报错处，源码已在目标版本；备份分支名会打印。
- 更新后异常：源码可 `git reset --hard <backup/pre-update-时间>`；profile 配置有同时间戳的 `.bak-profile-*` / `.bak-compat-*` / `.bak-plugin-disabled-*`；然后在外部终端重新 `pnpm install --frozen-lockfile && pnpm run clean && pnpm run build`，重装 profile，重启。
- 更新日志：`~/.dsh/update-last.log`；插件自动禁用记录：`~/.dsh/plugin-autodisable.log`；构建日志：`~/.dsh/dsh-build.log`。

## 六、体检与日常 git

- `update-dsh.cmd` 成功后自动跑体检；平时可 `local\doctor.cmd`（`-Quick` 跳过 fork 网络拉取）。
- 体检项：git 状态/源码是否仍在官方线/fork 同步、构建产物与版本、两个指针、启动器契约、`web` 的 `dsh-settings` 版本钉定、两个 profile 的 `dsh-tui`/全局 TUI 版本、`file://` 外部引用、`--dump-config` 是否跳过 bundle。
- 启动器 `~/.dsh/custom.cmd` 每次启动前调用 `~/.dsh/bin/ensure-dsh-build.mjs`：源码指纹变了而依赖锁没变时自动增量重建 `build:artifacts`；依赖锁变了先 `pnpm install --frozen-lockfile`，再重建。

常用 git 命令：

| 命令 | 作用 |
|---|---|
| `git status` | 工作树状态（更新要求干净） |
| `git log --oneline -5` | 最近提交 |
| `git branch -a` | 看 `archive/a9-empty-body-400` 等归档分支 |
| `git show archive/a9-empty-body-400` | 查看 A9 原始提交与 diff |
| `git diff 39ff902753..HEAD` | 看当前本地工具/文档相对官方基点的改动 |
| `git add <文件>` / `git commit -m "说明"` | 提交本地工具/文档 |
| `git push mine my-custom-020` | 手动推 fork（重写历史后加 `--force-with-lease`） |

## 七、以后想临时试一条源码补丁

优先在单独分支上试，不污染活动分支；记录原因、改法、验证用例。A9 已按此规则归档，见 `local/A9-empty-body-400.md`。若补丁最终必须长期保留，再评估是否值得让活动分支带源码提交；当前策略是**只走官方源码**。

## 八、更多

- 本地工具与插件策略：`local/README.md`
- A9 归档详情：`local/A9-empty-body-400.md`
- 换机 / 另一台电脑：`local/UPDATE-ON-ANOTHER-MACHINE.md`、`local/PORTING.md`
