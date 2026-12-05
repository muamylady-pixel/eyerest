# EyeRest · 护眼提醒

一个极简的 macOS 菜单栏护眼提醒小工具：每隔一段时间提醒你离开屏幕休息一下，帮你守住「20-20-20」护眼法则。

原生 Swift 编写 · 无第三方依赖 · 不联网 · 不收集任何数据。

![设置界面](screenshots/settings.png)

## 为什么做这个

长时间盯屏幕，眼睛干涩、发胀，往往是因为忘了眨眼、忘了看远处。

系统自带提醒要么太重，要么容易被点掉。EyeRest 只做一件事：

> 每看屏 20 分钟，弹一次窗，让你真正离开屏幕休息 20 秒。

弹窗只有一个按钮：第一下开始倒计时（期间按钮锁死），休息结束响一声提示音，第二下才关闭。这 20 秒是真的让眼睛歇一会儿，不是点一下就完事。

## 功能

| 功能 | 说明 |
| --- | --- |
| 自定义提醒间隔 | 1–180 分钟，默认 20 分钟 |
| 自定义休息时长 | 5–120 秒，默认 20 秒 |
| 每天时段 | 只在设定时间内计时（默认 08:30–20:00），其余时间安静不打扰，支持跨午夜 |
| 按周几提醒 | 每天 / 工作日 / 周末 / 自定义周几组合 |
| 多提示音 | 14 种系统音效、Glass 增强版（比系统 Glass 响 5dB）、自定义音频（aiff / wav / mp3 / m4a） |
| 音量调节 | 0–100% |
| 不打扰 | 锁屏、屏幕休眠、手动暂停时不计时 |
| 菜单栏常驻 | 点一下图标即可操作，不占 Dock 栏 |
| 开机自启 | 可配置 LaunchAgent 自动启动 |
| 零依赖零网络 | 纯 Swift 编译，本机运行，不收集数据 |

## 安装

### 方式一：下载现成 App（推荐）

1. 到本项目的 **Releases** 页面下载 `EyeRest-1.1.0.zip`
2. 解压后把 `EyeRest.app` 拖进「应用程序」文件夹
3. 双击打开，菜单栏出现眼睛图标即安装成功

> 首次打开若提示「无法验证开发者」，到「系统设置 → 隐私与安全性」点「仍要打开」即可。

### 方式二：从源码编译

需要 macOS 13+ 和 Xcode 命令行工具（`xcode-select --install`）。

```bash
git clone https://github.com/muamylady-pixel/eyerest.git
cd eyerest
./build.sh          # 编译并安装到 ~/Applications/EyeRest.app
```

## 使用

点菜单栏的眼睛图标：

| 菜单项 | 作用 |
| --- | --- |
| 设置…（⌘,） | 改提醒间隔、休息时长、每天时段、提醒周期、提示音、音量 |
| 立即提醒一次 | 立即弹一次提醒 |
| 提示音 | 快速切换提示音，选中即试听 |
| 暂停 1 小时 / 恢复提醒 | 临时停止提醒 |
| 退出护眼提醒 | 完全退出，不再提醒 |

### 提醒弹窗

![提醒弹窗](screenshots/reminder.png)

- 第一下点「开始休息」：按钮锁死，开始倒计时。
- 倒计时期间：闭眼或看向 6 米外。
- 倒计时结束：响提示音，按钮变成「休息完成 · 点这里关掉」。
- 第二下点它：关闭弹窗，重新开始下一个间隔。

### 设置项说明

| 设置 | 范围 | 默认 |
| --- | --- | --- |
| 提醒间隔 | 1–180 分钟 | 20 分钟 |
| 每次休息 | 5–120 秒 | 20 秒 |
| 每天时段 | 00:00–23:59（开始 = 结束视为全天） | 08:30–20:00 |
| 提醒周期 | 每天 / 工作日 / 周末 / 自定义 | 每天 |
| 提示音 | Glass 增强版 / 系统音效 / 自定义文件 | Glass 增强版 |
| 音量 | 0–100% | 100% |

### 开机自启

```bash
cat > ~/Library/LaunchAgents/com.eyerest.reminder.plist <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>com.eyerest.reminder</string>
  <key>ProgramArguments</key>
  <array>
    <string>/usr/bin/open</string>
    <string>-g</string>
    <string>-a</string>
    <string>~/Applications/EyeRest.app</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
</dict>
</plist>
PLIST
launchctl load ~/Library/LaunchAgents/com.eyerest.reminder.plist
```

## 配置存储

所有设置保存在 `~/Library/Preferences/com.eyerest.reminder.plist`（UserDefaults）。删除该文件即恢复全部默认值。

## 隐私

EyeRest 不联网、不上传、不收集任何数据。所有计时、配置、提示音都在本机完成。

## 系统要求

- macOS 13.0 或更高版本
- 无需安装任何运行时或第三方库

## 常见问题

**为什么弹窗没有关闭按钮？**
休息窗口是刻意做成单按钮的：必须停下看屏 20 秒，才能关掉。这 20 秒是真休息。

**为什么休息结束还要再点一下？**
提示音响起后，你才点第二下。这样提示音不会被误触关掉，也确认你确实休息了。

**临时不想被提醒怎么办？**
菜单里「暂停 1 小时」，1 小时后自动恢复；或者直接「退出护眼提醒」。

**重启电脑后还会提醒吗？**
配置了 LaunchAgent（见上）就会自动启动。

**自定义提示音放哪？**
设置里选「自定义音频文件…」，会复制到 `~/Library/Application Support/EyeRest/sounds/`。

## 开源许可

[MIT License](LICENSE)

## 赞助

如果 EyeRest 帮到了你，欢迎**按次**请作者喝杯咖啡——一次性的，不用订阅、不按月扣钱，随意就好：

- 爱发电：[afdian.com/a/Zkyan](https://afdian.com/a/Zkyan)
- 支付宝 / 微信：扫下面的码

| 支付宝 | 微信 |
| --- | --- |
| ![](assets/alipay.jpg) | ![](assets/wechat.jpg) |

