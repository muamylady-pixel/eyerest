# EyeRest 1.1.0 使用审查报告

- 审查对象：`~/Documents/deepseek-harness/default-workspace/eyerest/`（README、main.swift、screenshots/、dist/EyeRest-1.1.0.zip）
- 审查方式：解压 zip 到 `~/Applications`，以普通用户路径走菜单栏 → 提醒弹窗 → 设置三 tab → 改配置保存 → 开机启动 → 收款码大图 → 关于页链接 → 退出；全程未用 sudo、未装系统级、未推仓库。
- 环境：macOS（本机 arm64），审查时间 2026-12-05。
- 结论：**有条件通过**。P0 阻断 0 条；P1 明显影响 2 条；P2 建议 9 条。P1 修复后可发布。

## 一、P1（明显影响，2 条）

### P1-1 关于页「GitHub」按钮点击不打开浏览器
- 复现：设置窗口 → 关于 tab → 点 `github.com/muamylady-pixel/eyerest`。
- 实测：连续点击 2 次，窗口无变化，Safari/Chrome 均无新标签；同一组「邮箱」按钮点击正常弹出邮件草稿「新邮件」；手动 `open -b com.apple.Safari https://github.com/muamylady-pixel/eyerest` 可正常打开。
- 违反：关于页唯一源码/反馈入口不可用，用户无法反馈或查看开源仓库。
- 怎么改：检查 `main.swift` 的 `openLink`（约 900–918 行）与 `openExternal`（约 619–636 行）；对 `https` 链接改用 `NSWorkspace.shared.open(url)` 前先校验 `URL(string:)`，或直接走 `open` 命令；修完在真实桌面点击验证一次。
- 备注：邮箱走 `mailto:` 正常、https 异常，怀疑是打开默认浏览器路径的问题，非网络（本机手动 open 同一 URL 成功）。

### P1-2 开机自启：只写/删 plist，不调用 launchctl，launchd 状态与设置不同步
- 复现：设置 → 勾选「登录电脑后自动运行」→ 保存；再打开设置取消勾选 → 保存。
- 实测：
  - 勾选后 `~/Library/LaunchAgents/com.eyerest.reminder.plist` 生成（415 B，`ProgramArguments=/Users/.../EyeRest.app/Contents/MacOS/EyeRest`，`RunAtLoad=true`）。
  - 但 `launchctl print gui/501/com.eyerest.reminder` 显示的仍是**旧 job**：`program=/usr/bin/open`、`arguments=/usr/bin/open -g -a /Users/.../EyeRest.app`，说明 launchd 里缓存的旧 job 未被新 plist 顶替（升级用户会命中）。
  - 取消勾选后 plist 已删，但 `launchctl print` 仍能查到该 job（直到手动 `bootout` 或重启才清）。
- 违反：设置页勾选/取消与实际自启行为可能不一致；从旧版本升级的用户会沿用旧启动方式。
- 怎么改：改用 `SMAppService.mainApp`（macOS 13+，与 LSUIElement 兼容），或写/删 plist 后显式 `launchctl bootstrap/bootout gui/$UID/com.eyerest.reminder`，并在设置页回读真实状态。

## 二、P2（建议，9 条）

1. **设置窗口复用不刷新**：`openSettings`（main.swift:542–552）只激活已存在窗口，不重建；同一会话内保存后重开设置，界面可能仍是旧值。改：保存后重建窗口内容或监听配置变更刷新控件。
2. **超范围输入静默钳位**：提醒间隔输入 205，保存后被静默改成 180（`defaults` 显示 180），界面无任何提示。改：输入时校验并提示合法范围。
3. **关于页文案写死**：写死「每 20 分钟提醒你休息 20 秒」，与实测配置（180 分钟）不符（main.swift 关于页约 780–834 行）。改：从 `defaults` 读实际值动态显示。
4. **日志路径非标准**：日志写 `~/.dsh/logs/eyerest-app.log`（main.swift:59–71），普通用户无此目录时 `FileHandle` 为空，日志静默丢失，且污染非标准路径。改：写 `~/Library/Logs/EyeRest/`。
5. **安装包含垃圾**：`unzip -l` 见 `__MACOSX/` 与 `._*` 文件；解压后 `~/Applications/__MACOSX` 残留。改：build.sh 复制资源前清理，package.sh 排除 `__MACOSX`、`.DS_Store`、`._*`。
6. **冗余图片**：`Resources/` 内 `alipay.jpg`、`wechat.jpg`、`combined.jpg`（约 470 KB）未被源码引用（只用 `qr-*.png`）。改：删除或接入。
7. **切 tab 窗口宽度跳变**：设置窗口 560 → 572（切到支持/关于页时），布局自适应初始尺寸不准。改：固定 `contentSize` 或统一约束。
8. **发布包与源码不同源**：`git status` 显示 `build.sh`、`main.swift` 已改未提交，`qr-alipay.png`/`qr-wechat.png` 等未跟踪；zip 与仓库 HEAD 不一致。改：发布前提交并打 tag，包从 tag 构建。
9. **文档缺口**：README 提「配置了 LaunchAgent」但无 plist 路径、取消方式、卸载步骤；菜单栏图标点击未能自动化验证（本机辅助功能未授权，`osascript` 读窗口被拒 -25211），建议在真实前台环境手测一次。

## 三、改进建议（优先级从高到低）

1. **先修 P1-1**：GitHub 按钮是用户反馈唯一入口，点不开等于断线；修完用真实鼠标点一次留证。
2. **开机自启改 SMAppService**：一次性解决「勾选不生效/取消不彻底/升级沿用旧 job」三类问题，也省掉手写 plist。
3. **日志与文案去硬编码**：日志挪 `~/Library/Logs`，关于页版本/间隔从配置读，避免「文档说 20 分钟、实际 180 分钟」的误导。
4. **打包流水线清理**：build/package 加 `__MACOSX`、`._*`、`.DS_Store` 排除，删未引用图片，包体可少约 0.5 MB。
5. **发布纪律**：源码提交 + tag 后再出包，README 补「卸载/开机启动」两节，降低支持成本。

## 四、清理状态

- 已清：`defaults delete com.eyerest.reminder`（回读为 `{}`，域文件空残留，无键值）；`launchctl bootout gui/501/com.eyerest.reminder`（`launchctl print` 已报 Could not find service）。
- **未清（被本机安全闸拦截，`rm -rf` workspace 外被拒）**：`~/Applications/EyeRest.app`、`~/Applications/__MACOSX`、`/tmp/winlist`。需手动执行：
  ```
  rm -rf ~/Applications/EyeRest.app ~/Applications/__MACOSX /tmp/winlist
  ```
- 测试进程：7 个 EyeRest 实例已全部 `killall EyeRest` 退出（SIGTERM，app 无 SIGTERM 处理，未落退出日志）。

## 五、未覆盖项（供复审）

- 菜单栏图标左键菜单/右键菜单：辅助功能未授权，无法自动点击验证；仅通过 `--demo` 验证了提醒弹窗链路（弹窗 380×176、倒计时 20 秒准确、提示音日志正常、第二下关闭正常）。
- `pkg` 安装路径（/Applications + 管理员权限）与 Gatekeeper 首次打开拦截：未实测（直接解压 app 启动成功）。
- 真实前台鼠标点击（本次多为 `desktop_*` 投递/`AXPress`），P1-1 建议在真实点击下复现确认。