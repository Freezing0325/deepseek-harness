# local/ —— 本地补丁与维护工具

这个目录放“本机对官方仓库做的维护性定制”，每条补丁都有归属和可执行的探针。

| 文件 | 用途 |
|---|---|
| `update-dsh.ps1` | 一键更新主脚本：选版本、rebase、停进程、装依赖、构建、更新 profile、体检、推送、重启 |
| `doctor.ps1` | 本地体检：git/fork、A9 spec、构建产物、指针、启动器、profile 版本与加载 |
| `doctor.cmd` | doctor 的 Windows 入口（找不到 pwsh 时回退 powershell） |
| `PORTING.md` | 换机 / 重装时要核对的仓库外资产与路径 |
| `UPDATE-ON-ANOTHER-MACHINE.md` | 另一台电脑同步更新时的操作说明 |

根目录的 `update-dsh.cmd` 调用 `local/update-dsh.ps1`；教程向说明在根目录 `GIT-GUIDE.md`。

## 一、源码补丁（A 类）

只在 `my-custom-020` 的本地提交里，rebase 时自动重放；spec 就是探针，doctor 会跑。

| # | 补丁 | 位置 | 探针 |
|---|---|---|---|
| A9 | OpenCode 路由网关对超窗流式请求返回 `400 status code (no body)` 时，归类为上下文超限，让压缩减量重试 | `packages/llm/llm-pi-ai/src/stream.ts` 的 `classifyPiAiError` | `packages/llm/llm-pi-ai/tests/convert.spec.ts` 的 `400 status code (no body)` 用例 |

历史补丁（A1 OpenCode 请求头、A2 桌面提醒、A3 标签页闪烁、A7 `session.events` getter）已迁到仓库外插件 `dsh-local-extras`（`D:\Code\dsh-kit\packages\dsh-local-extras-1.0.0.tgz`，两个实际 profile 都通过 `file:` 依赖它）；A4 等已随上游或其它方式退役，不在当前本地提交里。旧编号只是历史名称。

## 二、更新脚本怎么选版本

- 默认 `latest`：用 `npm view @deepseek-ai/dsh@latest version` 取版本号，再在 `origin/master` 上找 `package.json` 版本等于它的**最新提交**，而不是切 release 分支的 git tag（tag 不含主线后续修复）。
- 可 `-Channel next|alpha` 或 `-Version <版本>`。
- 脚本会在更新前检查目标版本的 Node `engines.node` 与 `packageManager` pnpm 版本。
- 兼容性预检：脚本会读取 profile 已安装外部 bundle 的 `engines.dsh` 或 `@deepseek-ai/dsh*` peer 范围，与目标版本比对。不兼容默认拒绝；`-AllowIncompatiblePlugins` 才写 `~/.dsh/profiles/<name>/compatibility.json` 的精确 `包@版本 -> [运行时版本]` 豁免。
- 当前 TUI 0.21.3 只声明兼容到 rc.2，升级 rc.4 需要该豁免；这不是“修好了兼容”，只是显式接受风险。每次升级后先在 TUI 里确认能进会话、能正常发消息。

## 三、doctor 检查项

1. git 当前分支/工作树/未完成操作；与 fork 的 ahead/behind（只是 WARN，不阻塞更新）。
2. A9 spec 探针（`-Quick` 跳过）。
3. `apps/cli/lib/bin.js`、`apps/web/dist/index.html` 存在；内置 CLI 报出的版本等于源码 `package.json`。
4. `~/.dsh/tree.txt` 指向本仓库；`.dsh-profile` 指向存在的 profile（目前是 `web`）。
5. 启动器 `~/.dsh/bin/deepseek.exe`、`deepseek.cmd`（--no-open、token 日志、CRLF）与 `~/.dsh/custom.cmd`（profile 指针 + ensure-dsh-build 自动构建钩子）。
6. `web`、`dsh-tui` 两个 profile：`package.json` 存在；`web` 的 `@deepseek-ai/dsh-settings` 与宿主版本一致且已安装同版本；`dsh-tui` 声明与实装版本一致、全局副本也一致；`file:` 本地依赖存在；`cordis.patch.yml` 里 `file:///` 引用可达；用内置 CLI `--profile <名字> --dump-config` 验证没有 `skipping profile bundle` / 加载错误。

退出码 0 = 无 FAIL（WARN 可接受）；1 = 有 FAIL。更新脚本在 doctor 失败时不会重启 dsh。

## 四、仓库外资产（不归 git 管）

- `~/.dsh/bin/`：`deepseek.exe`、`deepseek.cmd`、`dsh.cmd`、`custom.cmd`、`ensure-dsh-build.mjs`、`tui-align.mjs` 等启动器/辅助脚本。改动分发逻辑后要按 `PORTING.md` 重编并保持 console 子系统。
- `~/.dsh/profiles/{web,dsh-tui,headless}/`：本机 profile 配置与依赖（`package.json`、`pnpm-workspace.yaml`、`cordis.patch.yml`、`compatibility.json`、`node_modules`）。
- `~/.dsh/.credentials.yaml`、`sessions/`、`storages/`、`settings.yaml`、`mode.txt`：凭据与会话数据，绝不入 git。
- `D:\Code\dsh-kit\packages\dsh-local-extras-1.0.0.tgz`：本地插件分发包；`D:\Code\dsh-kit\tools\` 是机器本地体检/修复工具（`dsh-preflight.mjs` 等）。

旧版 `fix-022.*`、`fix-030.ps1`、`setup-020.ps1`、`local/profile/` 是过期的一次性迁移/模板，已删除，历史可在 git 与 `backup/` 分支查看。
