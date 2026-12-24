# local/ —— 本地维护工具（源码跟官方）

这个目录放本机对官方仓库的**工具和文档**，不携带运行时代码补丁。

| 文件 | 用途 |
|---|---|
| `update-dsh.ps1` | 一键更新：选版本、rebase 文档/工具提交、自动处理插件兼容、停进程、安装构建、更新 profile、体检、推送、重启 |
| `doctor.ps1` | 本地体检：git 状态与源码官方线、fork、构建产物、指针、启动器、profile 版本与加载 |
| `doctor.cmd` | doctor 的 Windows 入口 |
| `A9-empty-body-400.md` | 已归档补丁 A9 的记录与恢复方法 |
| `PORTING.md` | 换机 / 重装时的仓库外资产清单 |
| `UPDATE-ON-ANOTHER-MACHINE.md` | 另一台电脑同步说明 |

## 一、补丁现状

当前活动分支 `my-custom-020` **不带任何源码补丁**，只在官方 master 的 `0.3.0-rc.4` 提交 `39ff902753` 之上保留本地工具/文档提交。

| 项 | 现状 |
|---|---|
| A9 空 body 400 归类上下文超限 | 已从活动分支摘除；归档在 `archive/a9-empty-body-400`，详情见 `A9-empty-body-400.md` |
| A1 请求头、A2 桌面提醒、A3 标签页闪烁、A7 `session.events` getter | 早已迁到仓库外插件 `dsh-local-extras` |
| A4 等历史补丁 | 已随上游或其它方式退役，不在当前本地提交 |

以后想临时验证某条源码补丁，优先在独立分支试验，不要长期留在活动分支。

## 二、一键更新与插件策略

`update-dsh.ps1` 默认 npm `latest`：找到 `origin/master` 上版本号等于目标的最新提交作为基点，只重放本地工具/文档提交。

插件兼容性**不再需要人工开关**：

- 普通第三方 bundle 不接受目标运行时 → 自动从该 profile 的 `package.json` 的 `dsh.profile.bundles` 移除（备份 `*.bak-plugin-disabled-<时间>`），打印告警并写入 `~/.dsh/plugin-autodisable.log`；
- `@deepseek-harness-tui/dsh-tui` 是界面本体，禁用就没有 TUI → 自动写精确版本的 `compatibility.json` 豁免并尝试加载，同时提示风险；若新 TUI 异常，可用 `deepseek web` 或回滚；
- 旧参数 `-AllowIncompatiblePlugins` 仍接受但无作用。

官方启动层的降级行为（`app-boot`源码）：不兼容普通插件行标 disabled 并打印；不兼容 bundle 跳过并打印；非必需插件激活/导入失败只告警、兄弟插件继续；核心必需插件失败才中止启动并写诊断。TUI 自身另有只读 `safe` 模式，不会自动删除插件。

参数：`-Check`（只读，可在 dsh 内运行）、`-Channel latest|next|alpha`、`-Version <版本>`、`-Yes`、`-NoPush`、`-NoRestart`。必须在 **dsh 之外的终端**执行真正更新。

## 三、doctor 检查项

1. git 当前分支/工作树/未完成操作；与 `origin/master` 的 merge-base 之间 `packages/`、`apps/`、`vendor/` 是否零改动；与 fork 的 ahead/behind（`-Quick` 跳过网络 fetch）。
2. `apps/cli/lib/bin.js`、`apps/web/dist/index.html` 存在；内置 CLI 报出的版本等于源码 `package.json`。
3. `~/.dsh/tree.txt` 指向本仓库；`.dsh-profile` 指向存在的 profile（目前 `web`）。
4. 启动器 `~/.dsh/bin/deepseek.exe`、`deepseek.cmd`（--no-open、token 日志、CRLF）与 `~/.dsh/custom.cmd`（profile 指针 + ensure-dsh-build 自动构建钩子）。
5. `web`、`dsh-tui` 两个 profile：`web` 的 `@deepseek-ai/dsh-settings` 与宿主同版本且已安装；`dsh-tui` 声明与实装版本一致、全局副本一致；`file:` 本地依赖存在；`cordis.patch.yml` 里 `file:///` 引用可达；`--profile <名字> --dump-config` 没有 `skipping profile bundle` / 加载错误。

退出码 0 = 无 FAIL（WARN 可接受）；1 = 有 FAIL。更新脚本在 doctor 失败时不重启。

## 四、仓库外资产

- `~/.dsh/bin/`：`deepseek.exe`、`deepseek.cmd`、`dsh.cmd`、`custom.cmd`、`ensure-dsh-build.mjs`、`tui-align.mjs` 等启动器/辅助脚本。
- `~/.dsh/profiles/{web,dsh-tui,headless}/`：本机 profile 配置与依赖（`package.json`、`pnpm-workspace.yaml`、`cordis.patch.yml`、`compatibility.json`、`node_modules`）。
- `~/.dsh/.credentials.yaml`、`sessions/`、`storages/`、`settings.yaml`、`mode.txt`：凭据与会话数据，绝不入 git。
- `D:\Code\dsh-kit\packages\dsh-local-extras-1.0.0.tgz`：本地插件分发包；`D:\Code\dsh-kit\tools\` 是机器本地体检/修复工具。

旧版 `fix-022.*`、`fix-030.ps1`、`setup-020.ps1`、`local/profile/` 已删除，历史可在 git 与备份分支查看。
