# 在另一台电脑上同步 dsh 更新

前提：那台机器已有本仓库检出（`D:\Code\deepseek-harness`，分支 `my-custom-020`）、Node/pnpm 满足要求、有 `~/.dsh` 配置与启动器。仓库外资产的核对见 `local/PORTING.md`。

## 推荐流程（在外部终端 / PowerShell，不要在 dsh 会话里）

1. 确认没有未提交改动，并备份本地提交：

```powershell
cd D:\Code\deepseek-harness
git status
git branch backup/pre-sync-<日期>
```

2. 如果那台机器**没有自己额外的提交**（通常如此），直接对齐 fork 最新分支（上游更新会 rebase 重写 `my-custom-020` 历史，所以必须 reset，不要 `git pull`）：

```powershell
git fetch mine
git checkout my-custom-020
git reset --hard mine/my-custom-020
```

⚠️ 若 `git log --oneline mine/my-custom-020..HEAD` 非空，说明那台还有未推送的提交：先不要 reset，把那几条记下来或告诉助手，由这边合并后再同步。

3. 跑一键脚本完成本机侧（安装依赖、构建、同步 profile 并重启）：

```powershell
.\update-dsh.cmd -AllowIncompatiblePlugins -Yes
```

它检测到源码已在目标版本，会跳过 rebase，直接做 root install/build、profile `dsh-settings` 版本同步与安装、兼容豁免、doctor、按需推送，最后新开 dsh 窗口。首次升级到 rc.4 同样需要 `-AllowIncompatiblePlugins`（TUI 0.21.3 的 peer 只声明到 rc.2）。

## 如果另一台机器还没配好

仅当那棵树的 `~/.dsh/profiles` 缺配置时，才从旧机器拷 profile 的 `package.json` / `pnpm-workspace.yaml` / `cordis.patch.yml`，改好其中绝对路径，再运行上面的脚本。

## 验收

脚本最后应输出 `RESULT: PASS`（允许 fork 尚未同步的 WARN 由脚本推送后消除）。重启后在 TUI 里发一条消息确认模型路由正常；Web 模式用 `deepseek web` 验证。
