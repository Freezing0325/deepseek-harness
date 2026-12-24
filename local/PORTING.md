# 换机 / 重装核对清单

仓库只保存源码与 `local/` 工具。下面这些是本机资产，换机时从旧机器拷或重新配置。

## 1. 仓库

```powershell
git clone -b my-custom-020 https://github.com/Freezing0325/deepseek-harness.git D:\Code\deepseek-harness
cd D:\Code\deepseek-harness
git remote add origin https://github.com/deepseek-ai/deepseek-harness.git   # 已存在则跳过
git remote add mine  https://github.com/Freezing0325/deepseek-harness.git  # 已存在则跳过
```

必须使用 `my-custom-020`；不要新建带版本号的目录，也不要为同一套环境保留第二个检出——`tree.txt`、`.dsh-profile` 和一个 profile 一个目录只服务这一棵树。

## 2. 运行时前置

- Node `^24.22.3 || >=26.13.1`（当前 24.22.3）；pnpm `11.28.5`（`packageManager` 要求）。
- PowerShell 7（`pwsh`）；git 需能访问 GitHub；本机 git 配了 `http.proxy=http://127.0.0.1:7897`，用 Clash Verge 混合端口。
- `~/.dsh/.credentials.yaml`：API 凭据（从旧机器拷，勿入库）。

## 3. `~/.dsh` 仓库外资产

| 资产 | 说明 |
|---|---|
| `bin/deepseek.exe`、`bin/deepseek.cs`、`bin/deepseek.cmd` | 主启动器。`deepseek.cmd` 必须 CRLF + ASCII-only；`deepseek.cs` 用 `csc /target:exe /codepage:65001` 保持 console 子系统 |
| `custom.cmd` | 实际执行入口：读 `~/.dsh/tree.txt` 与 `<树>\.dsh-profile`，启动前调用 `bin/ensure-dsh-build.mjs` 自动按源码指纹构建，然后跑 `apps/cli/lib/bin.js` |
| `bin/dsh.cmd`、`bin/tui-align.mjs` | `dsh` 转发 shim 与全局 TUI 版本对齐脚本 |
| `bin/ensure-dsh-build.mjs` | 启动前自动构建辅助：`pnpm-lock` 变了才 `pnpm install --frozen-lockfile`，再 `pnpm run build:artifacts`；状态在 `dsh-build-state.json`，日志 `dsh-build.log` |
| `profiles/` | `web`（Web profile，含 `dsh-local-extras`、`dsh-tui`、钉宿主同版本的 `dsh-settings`）、`dsh-tui`（TUI profile，含 `dsh-local-extras`、`dsh-tui@0.21.3`、`claude-agent-sdk`）、`headless`（最小） |
| `profiles/*/cordis.patch.yml` | provider/模型清单、插件启用与本地 `file:///` 引用；其中绝对路径要按新机器改。`web` 与 `dsh-tui` 的 LLM 配置互相点名，改一边要同步另一边 |
| `mode.txt` | 默认模式（当前 `tui`） |
| `tree.txt`、`<树>\.dsh-profile` | 两个指针：当前树 `D:\Code\deepseek-harness`，当前默认 profile `web` |
| `plugins/`、`.dsh/` 下的临时开关 | 例如 `proxy-bridge.cjs`、`notes-enabled`、`rea-disabled` 等，按需拷贝 |
| `D:\Code\dsh-kit\packages\dsh-local-extras-1.0.0.tgz` | 本地插件分发包；profile 的 `file:` 依赖指向它 |
| `D:\Code\dsh-kit\tools\` | 机器本地的预检/修复工具（`dsh-preflight.mjs`、`dsh-session-integrity.mjs`、`fix-pnpm-virtual-store.ps1` 等） |

换机时可直接从旧机器拷 `~/.dsh/profiles/{web,dsh-tui,headless}` 下的 `package.json`、`pnpm-workspace.yaml`、`cordis.patch.yml`（不要拷 `node_modules` 与锁文件），并在新机器按需改 `file:///` 绝对路径。随后外部终端运行：

```powershell
cd D:\Code\deepseek-harness
.\update-dsh.cmd -AllowIncompatiblePlugins -Yes
```

脚本会安装依赖、把 profile 的 `dsh-settings` 钉到目标版本、重装 profile 插件、体检并重启。

## 4. 两个容易踩的坑

1. **动过目录/重命名树**：检查 `<树>\node_modules\.modules.yaml` 的 `virtualStoreDir` 是否等于 `<树>\node_modules\.pnpm`；不一致时 pnpm 会判定要重装并交互提问，隐藏窗口没人回答会卡死。修法：`pwsh -File D:\Code\dsh-kit\tools\fix-pnpm-virtual-store.ps1`。不要因此重装 dsh。
2. **动过 `~/.dsh/sessions/`**：会话日志首行内嵌了 cwd，搬目录不改 header 会被判 `corrupt session log`，工作区注册失效、工作区列表空、TUI 打不开。先跑 `node D:\Code\dsh-kit\tools\dsh-session-integrity.mjs check`；它只读，按输出修复。

其他已固化在脚本里的规则：不要手动跑 `tsc -b`（内存不够），用 `pnpm run build`；Windows 构建把 `TEMP/TMP` 指向树外临时目录，避免 Vite esbuild 因系统 Temp 被占用而 `Access is denied`；profile 的 `pnpm-workspace.yaml` 若坏掉，pnpm install 会失败，先备份再按正常格式修。
