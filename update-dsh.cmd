@echo off
rem ============================================================
rem  dsh 一键更新脚本
rem  作用：拉取官方最新版本，并把本地定制补丁重放到最新上游之上
rem  用法：双击本文件，或在命令行执行 update-dsh.cmd
rem  前置：Clash 代理在运行（git fetch 走 127.0.0.1:7897）
rem  详见同目录 GIT-GUIDE.md（git 操作教学）
rem ============================================================
setlocal
cd /d "%~dp0"

echo [1/7] 检查工作树状态...
git status --porcelain | findstr /r /c:"." >nul
if not errorlevel 1 (
  echo.
  echo  *** 警告：存在未提交的改动！ ***
  echo  未提交改动会阻止 rebase，请先处理：
  echo    查看：   git status
  echo    提交：   git add -A ^&^& git commit -m "描述你的改动"
  echo    丢弃：   git restore .    （危险，会丢失改动）
  echo  处理完再重新运行本脚本。
  goto :end
)
echo  工作树干净，可以更新。

echo [2/7] 拉取官方最新版本与你的 fork...
git fetch origin
if errorlevel 1 goto :git_error
git fetch mine
if errorlevel 1 echo  警告：拉取 fork 失败，fork 同步检查会退化（代理没开？）

echo [3/7] 本次官方更新（最近 10 条提交）:
git log --oneline HEAD..origin/master | more
echo.

echo [4/7] 重放本地补丁到最新上游（rebase）...
git rebase origin/master
if errorlevel 1 (
  echo.
  echo  *** rebase 遇到冲突，需要手动解决 ***
  echo  步骤：
  echo    1. git status          查看哪些文件冲突
  echo    2. 编辑冲突文件         去掉 ^<^<^<^<^<^< HEAD / ^=^=^=^=^=^= / ^>^>^>^>^>^> 标记，
  echo                            保留你想要的内容
  echo    3. git add 已解决的文件
  echo    4. git rebase --continue  继续
  echo  放弃本次合并：git rebase --abort
  echo  解决冲突的详细教程见 GIT-GUIDE.md
  goto :end
)

echo [5/7] 同步 master 分支到官方最新...
git branch -f master origin/master

echo [6/7] 更新依赖并同步构建产物...
call pnpm install
if errorlevel 1 (
  echo  依赖更新失败，请检查网络后手动运行: pnpm install
  goto :end
)
echo  清理陈旧构建产物（官方大版本更新后必须，否则残留 lib 会报错）...
call pnpm run clean
if errorlevel 1 goto :git_error
call pnpm run build
if errorlevel 1 (
  echo.
  echo  *** 构建失败！请先处理编译错误，再重启 dsh ***
  goto :end
)

call :run_doctor
echo.
echo  ============================================================
echo   更新完成！
echo   当前状态: my-custom-020 = 官方最新 + 你的本地补丁
echo   查看补丁: git log --oneline origin/master..my-custom-020
echo   推送到 fork: git push mine my-custom-020
echo   重启生效: deepseek stop 然后 deepseek web
echo  ============================================================
goto :end

:run_doctor
echo [7/7] 自检本地补丁与 fork 同步（local\doctor.ps1）...
set "PSEXE=powershell"
where pwsh >nul 2>nul && set "PSEXE=pwsh"
if not exist "%~dp0local\doctor.ps1" goto :no_doctor
call "%PSEXE%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0local\doctor.ps1"
if errorlevel 1 echo  自检有未通过项，请按上面提示处理（详见 local\README.md）
goto :eof

:no_doctor
echo  未找到 local\doctor.ps1，跳过自检
goto :eof

:git_error
echo.
echo  git 命令失败。常见原因：
echo   1. Clash 代理未运行（git 走 127.0.0.1:7897）
echo      - 运行 clash-auto fix，或手动打开 Clash Verge
echo   2. 网络异常
echo  修复后重新运行本脚本。
goto :end

:end
endlocal
pause
