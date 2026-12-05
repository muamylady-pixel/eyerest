// 护眼提醒 · 菜单栏常驻小应用（macOS 原生，无第三方依赖）
//
// 编译：
//   swiftc -O -swift-version 5 -o ~/Applications/EyeRest.app/Contents/MacOS/EyeRest \
//          ~/.dsh/bin/eye-rest-app/main.swift
//   codesign --force --deep -s - ~/Applications/EyeRest.app
//
// 行为：
//   1. 只在设定时段与周期内计时；锁屏 / 屏幕休眠 / 手动暂停时不计时；
//   2. 累计看屏到设定间隔后弹窗，提示休息（默认 20 分钟 / 休息 20 秒）；
//   3. 菜单「设置…」可改：提醒间隔、休息秒数、每天时段、提醒周期
//      （每天 / 工作日 / 周末 / 自定义周几组合）；
//   4. 菜单「提示音」可换提示音（系统音效 / 自定义音频），
//      设置窗口内可调音量 0–100%；
//   5. 配置保存在 UserDefaults，改完立即生效，重启 app 后仍在。
// 调试：open -a ~/Applications/EyeRest.app --args --demo  → 启动 2 秒后弹一次

import Cocoa
import ServiceManagement

// MARK: - 常量

let SYSTEM_SOUNDS = ["Basso", "Blow", "Bottle", "Frog", "Funk", "Glass", "Hero",
                     "Morse", "Ping", "Pop", "Purr", "Sosumi", "Submarine", "Tink"]

// 自定义音频存放目录（上架 App Store 时也会落在这里的沙盒容器内）
func soundsDirectory() -> String {
    let dir = NSHomeDirectory() + "/Library/Application Support/EyeRest/sounds"
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    return dir
}


// 按配置解析音效文件路径
func soundPath(kind: String, name: String) -> String? {
    switch kind {
    case "system":
        let p = "/System/Library/Sounds/\(name).aiff"
        return FileManager.default.fileExists(atPath: p) ? p : nil
    case "custom":
        let p = soundsDirectory() + "/" + name
        return FileManager.default.fileExists(atPath: p) ? p : nil
    default:
        return "/System/Library/Sounds/Glass.aiff"
    }
}

// 按当前配置生成音效对象
func makeSound() -> NSSound? {
    // 只影响这一条提醒音的音量；不动系统音量。兜底到系统 Glass
    let p = soundPath(kind: Settings.soundKind, name: Settings.soundName)
        ?? "/System/Library/Sounds/Glass.aiff"
    guard FileManager.default.fileExists(atPath: p) else { return nil }
    let s = NSSound(contentsOfFile: p, byReference: true)
    s?.volume = Float(Settings.soundVolume)
    return s
}

// 写日志（路径改成相对家目录，方便开源）
func appLog(_ message: String) {
    let line = "\(Date()) \(message)\n"
    // 日志统一写 ~/Library/Logs/EyeRest/，普通用户也有这个目录（不依赖开发环境的 .dsh）
    let dir = NSHomeDirectory() + "/Library/Logs/EyeRest"
    let path = dir + "/EyeRest.log"
    let fm = FileManager.default
    if !fm.fileExists(atPath: dir) {
        try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
    }
    if !fm.fileExists(atPath: path) {
        fm.createFile(atPath: path, contents: nil)
    }
    if let h = FileHandle(forWritingAtPath: path) {
        h.seekToEndOfFile()
        h.write(line.data(using: .utf8)!)
        h.closeFile()
    }
}

func formatMinute(_ m: Int) -> String {
    String(format: "%02d:%02d", m / 60, m % 60)
}

// MARK: - 配置（UserDefaults）

enum Settings {
    private static var d: UserDefaults { UserDefaults.standard }

    static func registerDefaults() {
        d.register(defaults: [
            "intervalMinutes": 20,
            "restSeconds": 20,
            "workStartMinute": 8 * 60 + 30,   // 08:30
            "workEndMinute": 20 * 60,          // 20:00
            "activeDays": 127,                 // 每天：周日..周六 全选
            "soundKind": "system",
            "soundName": "Glass",
            "soundVolume": 0.5
        ])
    }

    static var intervalMinutes: Int {
        get { d.integer(forKey: "intervalMinutes") }
        set { d.set(max(1, min(180, newValue)), forKey: "intervalMinutes") }
    }

    static var restSeconds: Int {
        get { d.integer(forKey: "restSeconds") }
        set { d.set(max(5, min(120, newValue)), forKey: "restSeconds") }
    }

    static var workStartMinute: Int {
        get { d.integer(forKey: "workStartMinute") }
        set { d.set(max(0, min(1439, newValue)), forKey: "workStartMinute") }
    }

    static var workEndMinute: Int {
        get { d.integer(forKey: "workEndMinute") }
        set { d.set(max(0, min(1439, newValue)), forKey: "workEndMinute") }
    }

    // 按周日=bit0 … 周六=bit6 存
    static var activeDays: Int {
        get { d.integer(forKey: "activeDays") }
        set { d.set(max(0, min(127, newValue)), forKey: "activeDays") }
    }

    static var soundKind: String {
        get { d.string(forKey: "soundKind") ?? "system" }
        set { d.set(newValue, forKey: "soundKind") }
    }

    static var soundName: String {
        get { d.string(forKey: "soundName") ?? "" }
        set { d.set(newValue, forKey: "soundName") }
    }

    /// 旧版本默认是 Glass 增强版，升级后统一回到系统 Glass
    static func migrateLegacySound() {
        if d.string(forKey: "soundKind") == "glassloud" || d.string(forKey: "soundKind") == nil {
            d.set("system", forKey: "soundKind")
            d.set("Glass", forKey: "soundName")
        }
    }

    static var soundVolume: Double {
        get { d.double(forKey: "soundVolume") }
        set { d.set(max(0, min(1, newValue)), forKey: "soundVolume") }
    }
}

// MARK: - 主应用

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var ticker: Timer?
    private var autoResumeTimer: Timer?
    private var elapsed: TimeInterval = 0
    private var paused = false
    private var screenLocked = false
    private var screensAsleep = false
    private var showingRest = false
    private var keepAlive: NSObjectProtocol?
    private var settingsWindow: SettingsWindowController?

    private var restWindow: NSWindow?
    private var restButton: NSButton?
    private var restHint: NSTextField?
    private var restTimer: Timer?
    private var restRemaining = 0
    private var restStarted = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        Settings.registerDefaults()
        Settings.migrateLegacySound()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        appLog("启动：statusItem=\(statusItem != nil) button=\(statusItem?.button != nil)")
        // 防止 App Nap 把定时器拖慢
        keepAlive = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep],
            reason: "Eye rest reminder timer")

        observeScreenState()
        rebuildMenu()
        startTicker()
        appLog("就绪：\(periodLabel()) \(timeRangeLabel()) 内每 \(Settings.intervalMinutes) 分钟提醒一次，每次休息 \(Settings.restSeconds) 秒")

        // 调试验证用：--demo 启动 2 秒后立即弹一次；--settings 直接打开设置窗口
        if CommandLine.arguments.contains("--demo") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                self?.fire()
            }
        }
        if CommandLine.arguments.contains("--settings") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                self?.openSettings()
                let args = CommandLine.arguments
                if let i = args.firstIndex(of: "--tab"), i + 1 < args.count, let n = Int(args[i + 1]) {
                    self?.settingsWindow?.selectTab(n)
                }
            }
        }
    }

    // MARK: - 屏幕状态（锁屏/休眠时不计时）

    private func observeScreenState() {
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(self, selector: #selector(screenDidLock),
                        name: NSNotification.Name("com.apple.screenIsLocked"), object: nil)
        dnc.addObserver(self, selector: #selector(screenDidUnlock),
                        name: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil)
        let wc = NSWorkspace.shared.notificationCenter
        wc.addObserver(self, selector: #selector(screensDidSleep),
                       name: NSWorkspace.screensDidSleepNotification, object: nil)
        wc.addObserver(self, selector: #selector(screensDidWake),
                       name: NSWorkspace.screensDidWakeNotification, object: nil)
    }

    @objc private func screenDidLock() {
        screenLocked = true
        appLog("屏幕已锁定：暂停计时")
        rebuildMenu()
    }

    @objc private func screenDidUnlock() {
        screenLocked = false
        appLog("屏幕已解锁：恢复计时")
        rebuildMenu()
    }

    @objc private func screensDidSleep() {
        screensAsleep = true
        appLog("屏幕休眠：暂停计时")
        rebuildMenu()
    }

    @objc private func screensDidWake() {
        screensAsleep = false
        appLog("屏幕唤醒：恢复计时")
        rebuildMenu()
    }

    // MARK: - 时间判断

    private func minuteOfDay() -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: Date())
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    private func inWorkWindow() -> Bool {
        let m = minuteOfDay()
        let s = Settings.workStartMinute
        let e = Settings.workEndMinute
        if s == e { return true }            // 开始=结束 视为全天
        if s < e { return m >= s && m < e }
        return m >= s || m < e               // 跨午夜
    }

    private func isActiveDay() -> Bool {
        let wd = Calendar.current.component(.weekday, from: Date())  // 1=周日 … 7=周六
        return (Settings.activeDays & (1 << (wd - 1))) != 0
    }

    private var canCount: Bool {
        return !paused && !screenLocked && !screensAsleep && !showingRest
            && isActiveDay() && inWorkWindow()
    }

    private func periodLabel() -> String {
        let days = Settings.activeDays
        if days == 127 { return "每天" }
        if days == 62 { return "工作日" }
        if days == 65 { return "周末" }
        if days == 0 { return "未选周期" }
        let names = ["日", "一", "二", "三", "四", "五", "六"]
        var parts: [String] = []
        for i in 0..<7 where (days & (1 << i)) != 0 { parts.append("周" + names[i]) }
        return parts.joined(separator: "、")
    }

    private func timeRangeLabel() -> String {
        if Settings.workStartMinute == Settings.workEndMinute { return "全天" }
        return "\(formatMinute(Settings.workStartMinute))–\(formatMinute(Settings.workEndMinute))"
    }

    // MARK: - 计时

    private func startTicker() {
        ticker?.invalidate()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            self?.tick()
        }
        t.tolerance = 0.2
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    private func tick() {
        // 时段外 / 非提醒日清零，避免次日从昨天的进度接着算
        guard isActiveDay(), inWorkWindow() else {
            if elapsed != 0 { elapsed = 0 }
            return
        }
        guard canCount else { return }
        elapsed += 1
        let interval = TimeInterval(Settings.intervalMinutes * 60)
        if elapsed >= interval {
            elapsed = 0
            fire()
        }
    }

    private func fire() {
        guard !showingRest else { return }   // 上一个弹窗没处理完不再叠
        showingRest = true
        showRestPanel()
    }

    // MARK: - 弹窗（单按钮，休息倒计时锁）

    private func showRestPanel() {
        restStarted = false
        restRemaining = Settings.restSeconds

        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 176),
                         styleMask: [.titled, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "护眼提醒"
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.standardWindowButton(.closeButton)?.isHidden = true
        w.standardWindowButton(.miniaturizeButton)?.isHidden = true
        w.standardWindowButton(.zoomButton)?.isHidden = true
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.level = .floating
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let content = w.contentView!

        let title = NSTextField(labelWithString: "该让眼睛歇 \(Settings.restSeconds) 秒了")
        title.font = .systemFont(ofSize: 20, weight: .semibold)
        title.frame = NSRect(x: 28, y: 110, width: 324, height: 28)

        let body = NSTextField(labelWithString: "看向 6 米外或闭眼，点下面的按钮开始计时。")
        body.font = .systemFont(ofSize: 13)
        body.textColor = .secondaryLabelColor
        body.frame = NSRect(x: 28, y: 80, width: 324, height: 20)

        let hint = NSTextField(labelWithString: "")
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .tertiaryLabelColor
        hint.frame = NSRect(x: 28, y: 58, width: 324, height: 18)

        let btn = NSButton(title: "开始休息 \(Settings.restSeconds) 秒", target: self,
                           action: #selector(restButtonPressed(_:)))
        btn.bezelStyle = .rounded
        btn.keyEquivalent = "\r"
        btn.frame = NSRect(x: 28, y: 22, width: 324, height: 32)

        content.addSubview(title)
        content.addSubview(body)
        content.addSubview(hint)
        content.addSubview(btn)

        restButton = btn
        restHint = hint
        restWindow = w

        w.center()
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        appLog("弹窗已显示：该让眼睛歇 \(Settings.restSeconds) 秒了")
    }

    @objc private func restButtonPressed(_ sender: NSButton) {
        if !restStarted {
            // 第一下：开始计时，按钮自锁
            restStarted = true
            restRemaining = Settings.restSeconds
            sender.isEnabled = false
            sender.title = "休息中… \(restRemaining) 秒"
            sender.keyEquivalent = ""
            restHint?.stringValue = "闭眼或看远处，倒计时结束前按钮不可点。"

            let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                self?.restTick()
            }
            t.tolerance = 0.1
            RunLoop.main.add(t, forMode: .common)
            restTimer = t
            appLog("第一下：开始休息计时 \(Settings.restSeconds) 秒")
        } else if restRemaining <= 0 {
            // 第二下：关掉弹窗
            closeRestPanel()
        }
    }

    private func restTick() {
        restRemaining -= 1
        guard let btn = restButton else { return }
        if restRemaining > 0 {
            btn.title = "休息中… \(restRemaining) 秒"
        } else {
            restTimer?.invalidate()
            restTimer = nil
            btn.isEnabled = true
            btn.title = "休息完成 · 点这里关掉"
            btn.keyEquivalent = "\r"
            restHint?.stringValue = "\(Settings.restSeconds) 秒到了。"
            playDoneSound()
            appLog("休息 \(Settings.restSeconds) 秒完成：已响提示音，按钮解锁，等用户点第二下关闭")
        }
    }

    private func playDoneSound() {
        if let s = makeSound() {
            s.stop()
            s.play()
        } else {
            NSSound.beep()
        }
        appLog("提示音已播放：\(Settings.soundKind) \(Settings.soundName) 音量 \(Int(Settings.soundVolume * 100))%")
    }

    private func closeRestPanel() {
        restTimer?.invalidate()
        restTimer = nil
        restStarted = false
        restRemaining = 0
        restWindow?.orderOut(nil)
        restWindow = nil
        restButton = nil
        restHint = nil
        showingRest = false
        elapsed = 0                      // 休息完从头开始下一个间隔
        appLog("弹窗已关闭：计时归零")
    }

    // MARK: - 菜单

    private func item(_ title: String, _ sel: Selector) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: "")
        i.target = self
        return i
    }

    private func item(_ title: String, _ sel: Selector, key: String) -> NSMenuItem {
        let i = item(title, sel)
        i.keyEquivalent = key
        i.keyEquivalentModifierMask = .command
        return i
    }

    private func rebuildMenu() {
        let menu = NSMenu()

        let headerTitle: String
        if paused {
            headerTitle = "护眼提醒 · 已暂停"
        } else if !isActiveDay() {
            headerTitle = "护眼提醒 · 今天不在提醒日（\(periodLabel())）"
        } else if !inWorkWindow() {
            headerTitle = "护眼提醒 · 非提醒时段 \(timeRangeLabel())"
        } else if screenLocked || screensAsleep {
            headerTitle = "护眼提醒 · 屏幕锁定，暂停计时"
        } else {
            headerTitle = "护眼提醒 · \(periodLabel()) \(timeRangeLabel()) · 每 \(Settings.intervalMinutes) 分钟"
        }
        let header = NSMenuItem(title: headerTitle, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        menu.addItem(.separator())
        menu.addItem(item("设置…", #selector(openSettings), key: ","))
        menu.addItem(item("立即提醒一次", #selector(remindNow)))

        let soundItem = NSMenuItem(title: "提示音", action: nil, keyEquivalent: "")
        soundItem.submenu = buildSoundMenu()
        menu.addItem(soundItem)

        menu.addItem(item(paused ? "恢复提醒" : "暂停 1 小时", #selector(togglePause)))
        menu.addItem(.separator())
        menu.addItem(item("关于 EyeRest", #selector(showAbout)))
        menu.addItem(item("退出护眼提醒", #selector(quitApp)))

        statusItem.menu = menu
        updateIcon()
    }

    private func buildSoundMenu() -> NSMenu {
        let m = NSMenu()
        let currentKind = Settings.soundKind
        let currentName = Settings.soundName

        func addRow(_ title: String, kind: String, name: String) {
            let i = NSMenuItem(title: title, action: #selector(selectSound(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = "\(kind)|\(name)"
            switch kind {
            case "system":
                i.state = (currentKind == "system" && currentName == name) ? .on : .off
            case "custom":
                i.state = (currentKind == "custom" && currentName == name) ? .on : .off
            default:
                i.state = currentKind == kind ? .on : .off
            }
            m.addItem(i)
        }

        for s in SYSTEM_SOUNDS {
            addRow("系统音效：\(s)", kind: "system", name: s)
        }
        m.addItem(.separator())
        let customTitle = currentKind == "custom" && !currentName.isEmpty
            ? "自定义：\(currentName)" : "自定义音频文件…"
        addRow(customTitle, kind: "custom", name: currentName)
        return m
    }

    private func updateIcon() {
        guard let button = statusItem?.button else {
            appLog("updateIcon：button 为 nil，图标无法设置")
            return
        }
        let symbol = paused ? "eye.slash" : "eye"
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: "护眼提醒") {
            img.isTemplate = true          // 跟随菜单栏亮/暗自动反色
            button.image = img
            button.imagePosition = .imageOnly
            button.title = ""
        } else {
            button.image = nil
            button.title = paused ? "休息中" : "护眼"
        }
        button.toolTip = paused ? "护眼提醒 · 已暂停" :
            "护眼提醒 · 每 \(Settings.intervalMinutes) 分钟休息 \(Settings.restSeconds) 秒"
    }

    // MARK: - 动作

    @objc private func showAbout() {
        openSettings()
        settingsWindow?.selectTab(1)
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let c = SettingsWindowController()
            c.onApply = { [weak self] in self?.applySettings() }
            settingsWindow = c
        }
        settingsWindow?.window?.center()
        settingsWindow?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        appLog("打开设置窗口")
    }

    private func applySettings() {
        elapsed = 0
        rebuildMenu()
        appLog("配置已更新：\(periodLabel()) \(timeRangeLabel())，每 \(Settings.intervalMinutes) 分钟，休息 \(Settings.restSeconds) 秒，提示音 \(Settings.soundKind) \(Settings.soundName)，音量 \(Int(Settings.soundVolume * 100))%")
    }

    @objc private func selectSound(_ sender: NSMenuItem) {
        guard let rep = sender.representedObject as? String else { return }
        let parts = rep.split(separator: "|", maxSplits: 1).map(String.init)
        let kind = parts.first ?? "system"
        let name = parts.count > 1 ? parts[1] : ""
        if kind == "custom" && name.isEmpty {
            // 选「自定义音频…」但还没有文件 → 打开设置窗口让用户挑
            openSettings()
            settingsWindow?.promptCustomSound()
            return
        }
        Settings.soundKind = kind
        Settings.soundName = name
        // 试听一下，方便确认
        if let s = makeSound() {
            s.stop()
            s.play()
        }
        rebuildMenu()
        appLog("提示音已切换：\(kind) \(name)")
    }

    @objc private func remindNow() {
        guard !showingRest else { return }
        elapsed = 0
        fire()
    }

    @objc private func togglePause() {
        if paused { resume(announce: true) } else { pause() }
    }

    private func pause() {
        paused = true
        elapsed = 0
        autoResumeTimer?.invalidate()
        autoResumeTimer = Timer.scheduledTimer(withTimeInterval: 60 * 60, repeats: false) { [weak self] _ in
            self?.resume(announce: true)
        }
        appLog("已暂停 1 小时")
        rebuildMenu()
    }

    private func resume(announce: Bool) {
        paused = false
        autoResumeTimer?.invalidate()
        autoResumeTimer = nil
        rebuildMenu()
        appLog("已恢复提醒")
        if announce {
            statusItem.button?.toolTip = "护眼提醒 · 每 \(Settings.intervalMinutes) 分钟休息 \(Settings.restSeconds) 秒"
        }
    }

    @objc private func quitApp() {
        appLog("退出")
        NSApp.terminate(nil)
    }
}

// MARK: - 设置窗口

final class SettingsWindowController: NSWindowController {
    var onApply: (() -> Void)?

    private var intervalField: NSTextField!
    private var intervalStepper: NSStepper!
    private var restField: NSTextField!
    private var restStepper: NSStepper!
    private var startPicker: NSDatePicker!
    private var endPicker: NSDatePicker!
    private var periodPopup: NSPopUpButton!
    private var dayButtons: [NSButton] = []
    private var soundPopup: NSPopUpButton!
    private var volumeSlider: NSSlider!
    private var autoStartCheck: NSButton!
    private var volumeLabel: NSTextField!
    private var customItemTitle: String = "自定义音频文件…"

    init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 540),
                         styleMask: [.titled, .closable],
                         backing: .buffered, defer: false)
        w.title = "EyeRest 护眼提醒"
        w.isReleasedWhenClosed = false
        super.init(window: w)
        buildUI()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: 界面

    private func label(_ text: String) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = .systemFont(ofSize: 13)
        l.alignment = .right
        l.widthAnchor.constraint(equalToConstant: 88).isActive = true
        return l
    }

    private func row(_ title: String, _ control: NSView) -> NSStackView {
        let r = NSStackView(views: [label(title), control])
        r.orientation = .horizontal
        r.spacing = 10
        r.alignment = .centerY
        return r
    }

    private func numberField(_ value: Int, min: Int, max: Int) -> NSTextField {
        let f = NSTextField(string: "\(value)")
        f.alignment = .right
        f.widthAnchor.constraint(equalToConstant: 56).isActive = true
        f.cell?.sendsActionOnEndEditing = true
        return f
    }

    private func dateFromMinute(_ m: Int) -> Date {
        var c = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        c.hour = m / 60
        c.minute = m % 60
        return Calendar.current.date(from: c) ?? Date()
    }

    private func minuteFromPicker(_ p: NSDatePicker) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: p.dateValue)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    private var tabView: NSTabView!

    private func buildUI() {
        guard let content = window?.contentView else { return }
        let tv = NSTabView()
        tv.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(tv)
        NSLayoutConstraint.activate([
            tv.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 8),
            tv.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -8),
            tv.topAnchor.constraint(equalTo: content.topAnchor, constant: 8),
            tv.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -8)
        ])
        tabView = tv

        let settingsPage = NSTabViewItem(identifier: "settings")
        settingsPage.label = "提醒设置"
        settingsPage.view = buildSettingsPage()
        tv.addTabViewItem(settingsPage)

        let aboutPage = NSTabViewItem(identifier: "about")
        aboutPage.label = "关于"
        aboutPage.view = buildAboutPage()
        tv.addTabViewItem(aboutPage)

        let supportPage = NSTabViewItem(identifier: "support")
        supportPage.label = "支持作者"
        supportPage.view = buildSupportPage()
        tv.addTabViewItem(supportPage)

        window?.center()
    }

    /// 切到指定标签页（0 设置 / 1 关于 / 2 支持作者）
    func selectTab(_ index: Int) {
        tabView?.selectTabViewItem(at: index)
    }

    // MARK: 页面一：提醒设置

    private func buildSettingsPage() -> NSView {
        let page = NSView()

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        page.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: page.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: page.trailingAnchor, constant: -18),
            stack.topAnchor.constraint(equalTo: page.topAnchor, constant: 16)
        ])

        // 1) 提醒间隔
        intervalField = numberField(Settings.intervalMinutes, min: 1, max: 180)
        intervalStepper = NSStepper()
        intervalStepper.minValue = 1
        intervalStepper.maxValue = 180
        intervalStepper.increment = 5
        intervalStepper.integerValue = Settings.intervalMinutes
        intervalStepper.target = self
        intervalStepper.action = #selector(intervalStepperChanged)
        let intervalBox = NSStackView(views: [intervalField, intervalStepper, NSTextField(labelWithString: "分钟")])
        intervalBox.orientation = .horizontal
        intervalBox.spacing = 8
        intervalBox.alignment = .centerY
        stack.addArrangedSubview(row("提醒间隔：", intervalBox))

        // 2) 休息时长
        restField = numberField(Settings.restSeconds, min: 5, max: 120)
        restStepper = NSStepper()
        restStepper.minValue = 5
        restStepper.maxValue = 120
        restStepper.increment = 5
        restStepper.integerValue = Settings.restSeconds
        restStepper.target = self
        restStepper.action = #selector(restStepperChanged)
        let restBox = NSStackView(views: [restField, restStepper, NSTextField(labelWithString: "秒")])
        restBox.orientation = .horizontal
        restBox.spacing = 8
        restBox.alignment = .centerY
        stack.addArrangedSubview(row("每次休息：", restBox))

        // 3) 每天时段
        startPicker = NSDatePicker()
        startPicker.datePickerStyle = .textFieldAndStepper
        startPicker.datePickerElements = [.hourMinute]
        startPicker.dateValue = dateFromMinute(Settings.workStartMinute)
        startPicker.widthAnchor.constraint(equalToConstant: 96).isActive = true

        endPicker = NSDatePicker()
        endPicker.datePickerStyle = .textFieldAndStepper
        endPicker.datePickerElements = [.hourMinute]
        endPicker.dateValue = dateFromMinute(Settings.workEndMinute)
        endPicker.widthAnchor.constraint(equalToConstant: 96).isActive = true

        let rangeBox = NSStackView(views: [startPicker, NSTextField(labelWithString: "至"), endPicker])
        rangeBox.orientation = .horizontal
        rangeBox.spacing = 8
        rangeBox.alignment = .centerY
        stack.addArrangedSubview(row("每天时段：", rangeBox))

        // 4) 提醒周期
        periodPopup = NSPopUpButton()
        periodPopup.addItems(withTitles: ["每天", "工作日（周一至周五）", "周末（周六、周日）", "自定义（选周几）"])
        periodPopup.target = self
        periodPopup.action = #selector(periodChanged)
        periodPopup.widthAnchor.constraint(equalToConstant: 220).isActive = true
        stack.addArrangedSubview(row("提醒周期：", periodPopup))

        // 5) 周几勾选
        let weekNames = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
        let weekTags = [2, 3, 4, 5, 6, 7, 1]   // Calendar weekday
        let dayRow = NSStackView()
        dayRow.orientation = .horizontal
        dayRow.spacing = 4
        for (idx, name) in weekNames.enumerated() {
            let b = NSButton(checkboxWithTitle: name, target: nil, action: nil)
            b.tag = weekTags[idx]
            b.font = NSFont.systemFont(ofSize: 12)
            b.state = (Settings.activeDays & (1 << (weekTags[idx] - 1))) != 0 ? .on : .off
            dayButtons.append(b)
            dayRow.addArrangedSubview(b)
        }
        stack.addArrangedSubview(row("", dayRow))

        // 6) 提示音
        soundPopup = NSPopUpButton()
        soundPopup.widthAnchor.constraint(equalToConstant: 220).isActive = true
        rebuildSoundPopup()
        soundPopup.target = self
        soundPopup.action = #selector(soundPopupChanged)
        let previewBtn = NSButton(title: "试听", target: self, action: #selector(previewSound))
        let soundBox = NSStackView(views: [soundPopup, previewBtn])
        soundBox.orientation = .horizontal
        soundBox.spacing = 8
        soundBox.alignment = .centerY
        stack.addArrangedSubview(row("提示音：", soundBox))

        // 7) 音量
        volumeSlider = NSSlider(value: Settings.soundVolume * 100, minValue: 0, maxValue: 100,
                                target: self, action: #selector(volumeChanged))
        volumeSlider.widthAnchor.constraint(equalToConstant: 180).isActive = true
        volumeLabel = NSTextField(labelWithString: "\(Int(Settings.soundVolume * 100))%")
        volumeLabel.widthAnchor.constraint(equalToConstant: 44).isActive = true
        let volumeBox = NSStackView(views: [volumeSlider, volumeLabel])
        volumeBox.orientation = .horizontal
        volumeBox.spacing = 8
        volumeBox.alignment = .centerY
        stack.addArrangedSubview(row("音量：", volumeBox))

        // 8) 开机启动
        autoStartCheck = NSButton(checkboxWithTitle: "登录电脑后自动运行", target: nil, action: nil)
        autoStartCheck.state = autoStartEnabled() ? .on : .off
        autoStartCheck.font = NSFont.systemFont(ofSize: 13)
        stack.addArrangedSubview(row("开机启动：", autoStartCheck))

        // 9) 底部按钮
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let cancelBtn = NSButton(title: "取消", target: self, action: #selector(cancel))
        cancelBtn.bezelStyle = .rounded
        let saveBtn = NSButton(title: "保存并应用", target: self, action: #selector(save))
        saveBtn.bezelStyle = .rounded
        saveBtn.keyEquivalent = "\r"
        let btnRow = NSStackView(views: [spacer, cancelBtn, saveBtn])
        btnRow.orientation = .horizontal
        btnRow.spacing = 10
        btnRow.alignment = .centerY
        stack.addArrangedSubview(btnRow)
        btnRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        // 按当前周期同步可选状态
        syncPeriodSelection()
        return page
    }

    // MARK: 页面二：关于

    private func buildAboutPage() -> NSView {
        let page = NSView()
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        page.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: page.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: page.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: page.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: page.trailingAnchor, constant: -24)
        ])

        let title = NSTextField(labelWithString: "EyeRest 护眼提醒")
        title.font = .systemFont(ofSize: 22, weight: .semibold)
        stack.addArrangedSubview(title)

        let version = NSTextField(labelWithString: "版本 \(appVersion())")
        version.font = .systemFont(ofSize: 12)
        version.textColor = .secondaryLabelColor
        stack.addArrangedSubview(version)

        let desc = NSTextField(wrappingLabelWithString: "每 \(Settings.intervalMinutes) 分钟提醒你休息 \(Settings.restSeconds) 秒，守住 20-20-20 护眼法则。\n不联网 · 不收集任何数据 · MIT 开源")
        desc.alignment = .center
        desc.font = .systemFont(ofSize: 13)
        desc.widthAnchor.constraint(equalToConstant: 420).isActive = true
        stack.addArrangedSubview(desc)

        let mailRow = NSStackView()
        mailRow.orientation = .horizontal
        mailRow.spacing = 8
        let mailLabel = NSTextField(labelWithString: "BUG 反馈 / 使用疑问：")
        mailLabel.font = NSFont.systemFont(ofSize: 13)
        mailLabel.textColor = .secondaryLabelColor
        let mailButton = NSButton(title: "kyan.31@outlook.com", target: self, action: #selector(openMail))
        mailButton.bezelStyle = .inline
        mailButton.isBordered = false
        mailButton.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        mailRow.addArrangedSubview(mailLabel)
        mailRow.addArrangedSubview(mailButton)
        stack.addArrangedSubview(mailRow)

        let linkBtn = NSButton(title: "github.com/muamylady-pixel/eyerest", target: self, action: #selector(openGitHub))
        linkBtn.bezelStyle = .rounded
        stack.addArrangedSubview(linkBtn)

        return page
    }

    // MARK: 页面三：支持作者

    private func buildSupportPage() -> NSView {
        let page = NSView()
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        page.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: page.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: page.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: page.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: page.trailingAnchor, constant: -16)
        ])

        let title = NSTextField(labelWithString: "如果 EyeRest 帮到了你")
        title.font = .systemFont(ofSize: 18, weight: .semibold)
        stack.addArrangedSubview(title)

        let desc = NSTextField(wrappingLabelWithString: "欢迎请我喝杯咖啡，金额随意。")
        desc.alignment = .center
        desc.font = .systemFont(ofSize: 12)
        desc.textColor = .secondaryLabelColor
        desc.widthAnchor.constraint(equalToConstant: 400).isActive = true
        stack.addArrangedSubview(desc)

        // 左右两张收款码，各 250，扫不清可点开大图
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .top
        row.spacing = 18
        row.addArrangedSubview(qrCell(imageName: "qr-alipay", caption: "支付宝", size: 250))
        row.addArrangedSubview(qrCell(imageName: "qr-wechat", caption: "微信", size: 250))
        stack.addArrangedSubview(row)

        let tip = NSTextField(labelWithString: "点一下二维码可打开大图放大扫")
        tip.font = .systemFont(ofSize: 11)
        tip.textColor = .tertiaryLabelColor
        stack.addArrangedSubview(tip)

        let linkBtn = NSButton(title: "爱发电：afdian.com/a/Zkyan", target: self, action: #selector(openAfdian))
        linkBtn.bezelStyle = .rounded
        stack.addArrangedSubview(linkBtn)

        return page
    }

    /// 单张收款码：图片按钮（点击打开大图）+ 下方平台名
    private func qrCell(imageName: String, caption: String, size: CGFloat) -> NSView {
        let cell = NSStackView()
        cell.orientation = .vertical
        cell.alignment = .centerX
        cell.spacing = 8

        let button = NSButton(image: NSImage(size: NSSize(width: size, height: size)), target: self, action: #selector(openQRImage(_:)))
        button.isBordered = false
        button.imageScaling = .scaleProportionallyUpOrDown
        button.identifier = NSUserInterfaceItemIdentifier(imageName)
        button.toolTip = "点击打开\(caption)收款码大图"
        button.widthAnchor.constraint(equalToConstant: size).isActive = true
        button.heightAnchor.constraint(equalToConstant: size).isActive = true
        if let img = bundleImage(imageName) {
            button.image = img
        } else {
            appLog("支持页：缺少 \(imageName) 图片")
        }
        cell.addArrangedSubview(button)

        let label = NSTextField(labelWithString: caption)
        label.font = .systemFont(ofSize: 22, weight: .medium)
        label.alignment = .center
        cell.addArrangedSubview(label)
        return cell
    }

    /// 点二维码 → 用「预览」打开大图
    @objc private func openQRImage(_ sender: NSButton) {
        guard let name = sender.identifier?.rawValue else { return }
        guard let url = Bundle.main.url(forResource: name, withExtension: "png") else {
            appLog("二维码大图未找到：\(name)")
            return
        }
        NSWorkspace.shared.open(url)
    }

    private func bundleImage(_ name: String) -> NSImage? {
        if let p = Bundle.main.path(forResource: name, ofType: "png") {
            return NSImage(contentsOfFile: p)
        }
        if let p = Bundle.main.path(forResource: name, ofType: "jpg") {
            return NSImage(contentsOfFile: p)
        }
        return nil
    }

    private func appVersion() -> String {
        return Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.1.0"
    }

    @objc private func openGitHub() {
        if let url = URL(string: "https://github.com/muamylady-pixel/eyerest") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openMail() {
        if let url = URL(string: "mailto:kyan.31@outlook.com") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openAfdian() {
        if let url = URL(string: "https://afdian.com/a/Zkyan") {
            NSWorkspace.shared.open(url)
        }
    }

    private func rebuildSoundPopup() {
        soundPopup.removeAllItems()
        for s in SYSTEM_SOUNDS {
            soundPopup.addItem(withTitle: "系统音效：\(s)")
            soundPopup.lastItem?.representedObject = "system|\(s)"
        }
        if Settings.soundKind == "custom" && !Settings.soundName.isEmpty {
            customItemTitle = "自定义：\(Settings.soundName)"
        } else {
            customItemTitle = "自定义音频文件…"
        }
        soundPopup.addItem(withTitle: customItemTitle)
        soundPopup.lastItem?.representedObject = "custom|\(Settings.soundKind == "custom" ? Settings.soundName : "")"

        // 选中当前配置
        for it in soundPopup.itemArray {
            if let rep = it.representedObject as? String {
                let parts = rep.split(separator: "|", maxSplits: 1).map(String.init)
                let kind = parts.first ?? ""
                let name = parts.count > 1 ? parts[1] : ""
                let match: Bool
                switch kind {
                case "system": match = Settings.soundKind == "system" && Settings.soundName == name
                case "custom": match = Settings.soundKind == "custom" && Settings.soundName == name
                default: match = Settings.soundKind == kind
                }
                if match { soundPopup.select(it); break }
            }
        }
    }

    private func syncPeriodSelection() {
        let days = Settings.activeDays
        let idx: Int
        if days == 127 { idx = 0 }
        else if days == 62 { idx = 1 }
        else if days == 65 { idx = 2 }
        else { idx = 3 }
        periodPopup.selectItem(at: idx)
        let custom = idx == 3
        for b in dayButtons { b.isEnabled = custom }
    }

    // MARK: 动作

    @objc private func intervalStepperChanged() {
        intervalField.integerValue = intervalStepper.integerValue
    }

    @objc private func restStepperChanged() {
        restField.integerValue = restStepper.integerValue
    }

    @objc private func periodChanged() {
        let custom = periodPopup.indexOfSelectedItem == 3
        for b in dayButtons { b.isEnabled = custom }
    }

    @objc private func soundPopupChanged() {
        guard let rep = soundPopup.selectedItem?.representedObject as? String else { return }
        if rep.hasPrefix("custom|") {
            promptCustomSound()
        }
    }

    @objc private func volumeChanged() {
        volumeLabel.stringValue = "\(Int(volumeSlider.doubleValue))%"
    }

    // MARK: 开机启动（LaunchAgent）

    private var autoStartPlist: String {
        NSHomeDirectory() + "/Library/LaunchAgents/com.eyerest.reminder.plist"
    }

    private func autoStartEnabled() -> Bool {
        if #available(macOS 13.0, *) {
            if SMAppService.mainApp.status == .enabled { return true }
        }
        return FileManager.default.fileExists(atPath: autoStartPlist)
    }

    /// 开机自动启动：macOS 13+ 使用 ServiceManagement 注册为登录项
    /// （会出现在「系统设置 → 登录项与扩展」）；失败时回退到 System Events 传统登录项。
    private func setAutoStart(_ on: Bool) {
        // 先清掉旧版 LaunchAgent，避免和登录项重复启动
        try? FileManager.default.removeItem(atPath: autoStartPlist)

        if #available(macOS 13.0, *) {
            do {
                if on {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
                appLog(on ? "已开启开机自动启动（登录项）" : "已关闭开机自动启动（登录项）")
                return
            } catch {
                appLog("登录项设置失败：\(error.localizedDescription)，改用传统方式")
            }
        }
        // 传统方式：System Events 登录项（同样出现在登录项列表）
        let script = on
            ? "make login item at end with properties {path:\"/Applications/EyeRest.app\", name:\"EyeRest\", hidden:false}"
            : "delete login item \"EyeRest\""
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", "tell application \"System Events\" to \(script)"]
        let pipe = Pipe()
        p.standardError = pipe
        do {
            try p.run()
            p.waitUntilExit()
            let errData = pipe.fileHandleForReading.readDataToEndOfFile()
            let err = String(data: errData, encoding: .utf8) ?? ""
            if p.terminationStatus == 0 {
                appLog(on ? "已开启开机自动启动（系统登录项）" : "已关闭开机自动启动（系统登录项）")
            } else {
                appLog("开关机自启失败：\(err)")
            }
        } catch {
            appLog("开机自启执行失败：\(error)")
        }
    }

    @objc private func previewSound() {
        // 用当前界面上的选择试听，不写配置
        var kind = Settings.soundKind
        var name = Settings.soundName
        if let rep = soundPopup.selectedItem?.representedObject as? String {
            let parts = rep.split(separator: "|", maxSplits: 1).map(String.init)
            kind = parts.first ?? "system"
            name = parts.count > 1 ? parts[1] : ""
        }
        guard let p = soundPath(kind: kind, name: name),
              let s = NSSound(contentsOfFile: p, byReference: true) else {
            NSSound.beep()
            return
        }
        s.volume = Float(volumeSlider.doubleValue / 100.0)
        s.play()
    }

    /// 打开文件面板选择自定义提示音，选完自动更新下拉框
    func promptCustomSound() {
        let panel = NSOpenPanel()
        panel.allowedFileTypes = ["aiff", "aif", "wav", "mp3", "m4a", "caf"]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "选择提示音音频文件（aiff / wav / mp3 / m4a）"
        guard panel.runModal() == .OK, let url = panel.url else {
            // 取消了：下拉框恢复当前配置
            rebuildSoundPopup()
            return
        }
        let dest = soundsDirectory() + "/" + url.lastPathComponent
        try? FileManager.default.removeItem(atPath: dest)
        do {
            try FileManager.default.copyItem(at: url, to: URL(fileURLWithPath: dest))
        } catch {
            appLog("复制自定义提示音失败：\(error)")
            rebuildSoundPopup()
            return
        }
        Settings.soundKind = "custom"
        Settings.soundName = url.lastPathComponent
        rebuildSoundPopup()
        appLog("自定义提示音已导入：\(url.lastPathComponent)")
    }

    private func dayMask() -> Int {
        var mask = 0
        for b in dayButtons where b.state == .on {
            mask |= (1 << (b.tag - 1))
        }
        return mask
    }

    @objc private func save() {
        // 强制提交正在编辑的文本框，否则直接点保存会读到旧值
        window?.makeFirstResponder(nil)
        Settings.intervalMinutes = Int(intervalField.intValue)
        Settings.restSeconds = Int(restField.intValue)
        Settings.workStartMinute = minuteFromPicker(startPicker)
        Settings.workEndMinute = minuteFromPicker(endPicker)

        let idx = periodPopup.indexOfSelectedItem
        switch idx {
        case 0: Settings.activeDays = 127
        case 1: Settings.activeDays = 62
        case 2: Settings.activeDays = 65
        default:
            let mask = dayMask()
            Settings.activeDays = mask == 0 ? 127 : mask   // 一个都没选时退回每天
        }

        if let rep = soundPopup.selectedItem?.representedObject as? String {
            let parts = rep.split(separator: "|", maxSplits: 1).map(String.init)
            Settings.soundKind = parts.first ?? "system"
            Settings.soundName = parts.count > 1 ? parts[1] : ""
        }
        Settings.soundVolume = volumeSlider.doubleValue / 100.0
        setAutoStart(autoStartCheck.state == .on)

        onApply?()
        window?.close()
    }

    @objc private func cancel() {
        window?.close()
    }
}

// MARK: - 启动

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)   // 只在菜单栏，不进 Dock
app.run()
