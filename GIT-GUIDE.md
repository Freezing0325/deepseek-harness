# dsh 本地仓库 git 与更新指南

这份指南面向不熟悉 git 的你，只讲 `D:\Code\deepseek-harness` 这一个仓库的日常操作。

## 一、先记住现状

- `origin` = 官方 `deepseek-ai/deepseek-harness`；`mine` = 你的 fork `Freezing0325/deepseek-harness`。
- 唯一工作分支：`my-custom-020`（分支名里的 020 是历史名字，现在承载 0.3.0 线）。它是 fork 的默认分支。
- 本地分支 = 官方 master 上对应版本的提交 + 四条本地提交：
  1. A9 源码补丁：OpenCode 网关的空 body 400 归类为上下文超限；
  2. `local/` 本地工具与文档；
  3. doctor 的 ANSI 解析修复。
  4. 一键更新脚本、新版 doctor 与配套文档。
- 2026-12-24 的 npm `latest` 是 `0.3.0-rc.4`；`next` 是 `0.3.0-rc.5`；`alpha` 是 `0.4.0-alpha.1`。本次更新到 `latest` 对应的 `0.3.0-rc.4`。
- ⚠️ TUI 插件 `@deepseek-harness-tui/dsh-tui@0.21.3` 的 peer 只写到 `0.3.0-rc.2`。目标选到 rc.4 时，`web` 和 `dsh-tui` 两个 profile 都会因兼容性预检跳过它；需要脚本加 `-AllowIncompatiblePlugins`，它会给这两个 profile 写精确版本的 `compatibility.json` 风险豁免。升级后先确认 TUI 能正常进入和对话，异常就回滚。

## 二、以后更新：只用一个入口

**必须在 dsh 之外的终端运行**（新开 PowerShell / cmd，或在 Explorer 里双击 `update-dsh.cmd`）。不要在本 TUI 的会话或它的终端子进程里运行：安装依赖会抽掉正在运行的 dsh 的 `node_modules`，本会话会直接失去所有工具。

```powershell
cd D:\Code\deepseek-harness
.\update-dsh.cmd -Check                 # 只检查：目标版本、当前版本、兼容性预览，不改任何东西
.\update-dsh.cmd -AllowIncompatiblePlugins -Yes   # 本次（rc.4）真正更新
```

或者直接双击 `update-dsh.cmd`（没有参数时默认 `latest`；遇到 TUI 不兼容会停下来提示你加参数，不会硬升）。

脚本会按顺序做：

1. 检查不是在 dsh 会话里，工作树干净，没有未完成的 rebase；
2. `git fetch origin --tags` / `git fetch mine`；
3. 按 npm dist-tag 取目标版本号，再在 `origin/master` 上找到 `package.json` 版本等于该版本的最新提交（**不是**直接切 tag，tag 在 release 分支上，会丢掉主线修复）；
4. 校验 Node 与 pnpm 版本满足目标要求；
5. 扫描 profile 里的外部 bundle 是否兼容目标版本；不兼容时默认拒绝，带 `-AllowIncompatiblePlugins` 才给精确版本的 `compatibility.json` 豁免；
6. 建备份分支 `backup/pre-update-<时间>`，把本地提交 rebase 到目标；冲突会自动 `rebase --abort` 回到更新前并告诉你冲突文件；
7. 关闭使用这棵树的 dsh 进程（包括 TUI 和 web 服务；`-Yes` 跳过 5 秒倒计时）；
8. `pnpm install --frozen-lockfile` → `pnpm run clean` → `pnpm run build`（约 10 分钟）；
9. 把 `web` profile 的 `@deepseek-ai/dsh-settings` 钉到目标版本、同步 `pnpm-workspace.yaml` 的豁免条目，重装两个 profile 的插件，对齐全局 TUI；
10. 写回 `compatibility.json` 精确版本豁免（如有），更新启动器自动构建基线；
11. 跑 `local\doctor.ps1` 全量体检；有 FAIL 就停在这里不重启；
12. 安全时把分支推给 fork（`--force-with-lease`，只在 fork 仍等于更新前的已知状态时才推），最后新开一个 dsh 窗口。

### 常用参数

| 参数 | 作用 |
|---|---|
| `-Check` | 只读检查，可在 dsh 内部运行 |
| `-Channel latest|next|alpha` | 选择 npm dist-tag，默认 `latest` |
| `-Version 0.3.0-rc.5` | 精确版本号 |
| `-AllowIncompatiblePlugins` | 接受风险，写精确版本的 profile 兼容豁免（本次 rc.4 的 TUI 需要） |
| `-Yes` | 不等待 5 秒关闭倒计时（适合脚本/无人值守） |
| `-NoPush` | 不推 fork |
| `-NoRestart` | 更新完不自动新开 dsh 窗口 |

### 冲突 / 失败 / 回滚

- rebase 冲突：脚本已经自动 `git rebase --abort`，你的旧分支没有变；冲突文件会打印出来。这种情况找助手把补丁移植到新代码，不要硬往下跑。
- 构建失败：脚本会停在报错处并打印备份分支名。旧版本源码在 `backup/pre-update-<时间>`；恢复后需要在外部终端重新 `pnpm install`、`pnpm run build` 才能启动旧版。
- 更新后 TUI 异常：源码可 `git reset --hard backup/pre-update-<时间>` 回到旧提交；profile 里同时间戳的 `*.bak-profile-<时间>` / `*.bak-compat-<时间>` 是旧配置；再在外部终端跑 `pnpm install --frozen-lockfile && pnpm run clean && pnpm run build`，并 `pnpm install` 两个 profile，然后 `deepseek` 启动。拿不准就把日志 `~/.dsh/update-last.log` 和报错交给助手。
- git 里旧版本一直在；`backup/` 分支不要随手删。

## 三、体检与日志

- `update-dsh.cmd` 成功后自动跑 `local\doctor.ps1`；平时也可手动跑 `local\doctor.cmd`（加 `-Quick` 跳过 A9 单测）。
- 体检内容：git 状态与 fork 同步、A9 spec 探针、构建产物与版本、两个指针（`~/.dsh/tree.txt` 与 `<树>\.dsh-profile`）、启动器契约、`web` 的 `dsh-settings` 版本钉定、两个 profile 的 `dsh-tui` / 全局 TUI 版本、profile 的 `file://` 外部引用、以及用 `--dump-config` 验证两个 profile 没有 bundle 被跳过。
- 更新日志：`~/.dsh/update-last.log`；构建日志/状态：`~/.dsh/dsh-build.log`、`dsh-build-state.json`。
- 启动器 `~/.dsh/custom.cmd` 在启动前调用 `~/.dsh/bin/ensure-dsh-build.mjs`，源码指纹变了、而依赖锁没变时会自动重建 `build:artifacts`；依赖锁变了才先 `pnpm install --frozen-lockfile`。所以之后小改动（例如 git pull 后）通常退出再重开 dsh 就会自动构建。

## 四、日常 git 速查

| 命令 | 作用 |
|---|---|
| `git status` | 看当前改动（更新脚本要求干净） |
| `git log --oneline -5` | 最近提交 |
| `git log --oneline origin/master..my-custom-020` | 本地比主线多出的提交（会包含主线领先时的其他提交，注意看） |
| `git diff` | 看未提交改动 |
| `git add <文件>` / `git commit -m "说明"` | 提交 |
| `git stash` | 暂存未提交改动（可恢复） |
| `git fetch origin` | 只下载官方更新 |
| `git branch backup/<名字>` | 手工备份当前提交 |
| `git push --force-with-lease mine my-custom-020` | 历史被 rebase 重写后推 fork（外部终端执行） |

提交信息建议：`fix(范围): 说明` / `feat(范围): 说明` / `docs(local): 说明`。

## 五、新增本地源码补丁时

1. 改代码的同时写/更新对应 spec（它就是补丁探针）。
2. 提交到 `my-custom-020`，一个目的一个提交。
3. 在 `local/README.md` 的补丁表加一行，并把 spec 加进 `local/doctor.ps1` 的探针列表。
4. 外部终端跑 `local\doctor.cmd` 确认通过。
5. 若以后上游版本把补丁合入导致 rebase 自动丢弃，doctor 的 spec 仍应通过；确认上游确实覆盖后才把本地提交删掉。

## 六、更多

- 本地工具与补丁登记：`local/README.md`
- 换机 / 另一台电脑同步：`local/UPDATE-ON-ANOTHER-MACHINE.md`、`local/PORTING.md`
