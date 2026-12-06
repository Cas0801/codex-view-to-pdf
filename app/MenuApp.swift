import AppKit
import Carbon
import UserNotifications

struct ChatWindow {
    let pid: pid_t
    let id: Int
    let bounds: CGRect
    let title: String
    let bundle: String

    static func find(app: NSRunningApplication) -> ChatWindow? {
        guard let bundle = app.bundleIdentifier,
              bundle.localizedCaseInsensitiveContains("codex") || bundle.localizedCaseInsensitiveContains("chatgpt"),
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                        kCGNullWindowID) as? [[String: Any]] else { return nil }
        for window in windows {
            guard window[kCGWindowOwnerPID as String] as? Int == Int(app.processIdentifier),
                  window[kCGWindowLayer as String] as? Int == 0,
                  let id = window[kCGWindowNumber as String] as? Int,
                  let boundsInfo = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsInfo as CFDictionary),
                  bounds.width >= 260, bounds.height >= 240 else { continue }
            return ChatWindow(pid: app.processIdentifier, id: id, bounds: bounds,
                              title: window[kCGWindowName as String] as? String ?? "", bundle: bundle)
        }
        return nil
    }
}

struct SavedRegion: Codable {
    let boundsSize: CGSize
    let relative: CGRect
    let bundle: String

    func region(in window: ChatWindow) -> CGRect? {
        guard boundsSize == window.bounds.size, bundle == window.bundle else { return nil }
        return relative.offsetBy(dx: window.bounds.minX, dy: window.bounds.minY)
    }
}

final class SelectionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class SelectionView: NSView {
    let completed: (CGRect?) -> Void
    let windowRect: CGRect
    var anchor: CGPoint?
    var selection = CGRect.zero

    init(frame: CGRect, windowRect: CGRect, completed: @escaping (CGRect?) -> Void) {
        self.windowRect = windowRect
        self.completed = completed
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func draw(_ dirtyRect: CGRect) {
        NSColor.black.withAlphaComponent(0.38).setFill()
        let shade = NSBezierPath(rect: bounds)
        shade.appendRect(selection)
        shade.windingRule = .evenOdd
        shade.fill()
        let outline = NSBezierPath(rect: selection)
        outline.lineWidth = 2
        NSColor.systemBlue.setStroke()
        outline.stroke()
        let label = "拖选聊天正文，避开输入框和滚动条   ·   Esc 取消"
        let labelRect = CGRect(x: max(8, windowRect.minX + 12), y: max(8, windowRect.minY + 10),
                               width: min(390, bounds.width - 16), height: 34)
        NSColor.black.withAlphaComponent(0.82).setFill()
        NSBezierPath(roundedRect: labelRect, xRadius: 7, yRadius: 7).fill()
        (label as NSString).draw(at: CGPoint(x: labelRect.minX + 10, y: labelRect.minY + 8),
                                 withAttributes: [.foregroundColor: NSColor.white,
                                                  .font: NSFont.systemFont(ofSize: 14, weight: .medium)])
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        anchor = windowRect.contains(point) ? point : nil
        selection = .zero
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let anchor else { return }
        let point = convert(event.locationInWindow, from: nil)
        selection = CGRect(x: min(anchor.x, point.x), y: min(anchor.y, point.y),
                           width: abs(anchor.x - point.x), height: abs(anchor.y - point.y))
            .intersection(windowRect)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        guard selection.width >= 180, selection.height >= 180 else {
            NSSound.beep()
            return
        }
        completed(selection.integral)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == UInt16(kVK_Escape) { completed(nil) }
        else { super.keyDown(with: event) }
    }
}

final class MenuApp: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let state = NSMenuItem(title: "就绪", action: nil, keyEquivalent: "")
    var recent: URL?
    var panel: SelectionPanel?
    var running = false
    var hotkey: EventHotKeyRef?
    var hotkeyHandler: EventHandlerRef?
    let defaults = UserDefaults.standard

    var outputFolder: URL {
        if let path = defaults.string(forKey: "outputFolder") { return URL(fileURLWithPath: path) }
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ChatFrame", isDirectory: true)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        status.button?.image = NSImage(systemSymbolName: "doc.text.viewfinder", accessibilityDescription: "ChatFrame")
        state.isEnabled = false
        let menu = NSMenu()
        menu.addItem(state)
        menu.addItem(.separator())
        for (title, action) in [
            ("导出当前 Codex 聊天  ⌃⌥⌘P", #selector(exportChat)),
            ("重新框选并导出", #selector(reselect)),
            ("打开最近的 PDF", #selector(openRecent)),
            ("打开导出文件夹", #selector(openFolder)),
            ("更改导出文件夹…", #selector(chooseFolder)),
            ("检查权限…", #selector(permissions)),
            ("允许导出完成通知", #selector(enableNotifications)),
            ("退出", #selector(quit))
        ] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        status.menu = menu
        registerShortcut()
        UNUserNotificationCenter.current().delegate = self
    }

    private func registerShortcut() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            Unmanaged<MenuApp>.fromOpaque(context).takeUnretainedValue().exportChat()
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &hotkeyHandler)
        if result == noErr {
            let id = EventHotKeyID(signature: 0x43504446, id: 1)
            if RegisterEventHotKey(UInt32(kVK_ANSI_P), UInt32(controlKey | optionKey | cmdKey),
                                   id, GetApplicationEventTarget(), 0, &hotkey) == noErr { return }
        }
        state.title = "快捷键不可用，可从菜单导出"
    }

    @objc func exportChat() { start(forceSelection: false) }
    @objc func reselect() { start(forceSelection: true) }
    @objc func quit() { if !running { NSApp.terminate(nil) } }
    @objc func openRecent() {
        if let recent { NSWorkspace.shared.open(recent) } else { NSSound.beep() }
    }
    @objc func openFolder() {
        do {
            try FileManager.default.createDirectory(at: outputFolder, withIntermediateDirectories: true)
            NSWorkspace.shared.open(outputFolder)
        } catch { show("无法打开导出文件夹", error.localizedDescription) }
    }
    @objc func chooseFolder() {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.canCreateDirectories = true
        picker.directoryURL = outputFolder
        NSApp.activate()
        if picker.runModal() == .OK, let url = picker.url { defaults.set(url.path, forKey: "outputFolder") }
    }

    @objc func enableNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    @objc func permissions() {
        let recording = CGPreflightScreenCaptureAccess()
        let scrolling = CGPreflightPostEventAccess()
        let alert = NSAlert()
        alert.messageText = "ChatFrame 权限"
        alert.informativeText = "录屏：\(recording ? "已允许" : "未允许")\n自动滚动：\(scrolling ? "已允许" : "未允许")\n\n首次使用请在「隐私与安全」为「ChatFrame」开启录屏与系统录音，以及设备控制和数据访问（部分系统版本称无障碍），然后退出并重新打开本工具。"
        alert.addButton(withTitle: "好")
        if !recording || !scrolling { alert.addButton(withTitle: "请求缺少的权限") }
        NSApp.activate()
        if alert.runModal() == .alertSecondButtonReturn {
            if !recording { _ = CGRequestScreenCaptureAccess() }
            else if !scrolling { _ = CGRequestPostEventAccess() }
        }
    }

    private func start(forceSelection: Bool) {
        guard !running, panel == nil else { return }
        guard CGPreflightScreenCaptureAccess(), CGPreflightPostEventAccess() else {
            permissions()
            return
        }
        guard let app = NSWorkspace.shared.frontmostApplication, let window = ChatWindow.find(app: app) else {
            show("请先切到 Codex 聊天窗口", "打开目标聊天后，再按 Control + Option + Command + P。")
            return
        }
        guard let screen = NSScreen.screens.first,
              CGDisplayBounds(CGMainDisplayID()).contains(window.bounds) else {
            show("请把 Codex 移到主显示器", "窗口完整放在主显示器上后再导出。")
            return
        }
        if !forceSelection, let data = defaults.data(forKey: "selection"),
           let saved = try? JSONDecoder().decode(SavedRegion.self, from: data),
           let region = saved.region(in: window),
           window.bounds.contains(region) {
            run(window: window, region: region)
            return
        }

        let overlay = SelectionPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                     backing: .buffered, defer: false)
        overlay.isOpaque = false
        overlay.backgroundColor = .clear
        overlay.level = .floating
        overlay.hasShadow = false
        let view = SelectionView(frame: CGRect(origin: .zero, size: screen.frame.size),
                                 windowRect: window.bounds) { [weak self] region in
            overlay.orderOut(nil)
            overlay.contentView = nil
            self?.panel = nil
            guard let self, let region else { return }
            let saved = SavedRegion(boundsSize: window.bounds.size,
                                    relative: region.offsetBy(dx: -window.bounds.minX, dy: -window.bounds.minY),
                                    bundle: window.bundle)
            if let data = try? JSONEncoder().encode(saved) { self.defaults.set(data, forKey: "selection") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                self.run(window: window, region: region)
            }
        }
        panel = overlay
        overlay.contentView = view
        overlay.makeKeyAndOrderFront(nil)
        overlay.makeFirstResponder(view)
    }

    private func run(window: ChatWindow, region: CGRect) {
        guard !running else { return }
        running = true
        state.title = "正在启动导出…"
        status.button?.appearsDisabled = true
        let folder = outputFolder
        let name = window.title.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters))
            .filter { !$0.isEmpty }.joined(separator: "-").trimmingCharacters(in: .whitespaces)
        let date = DateFormatter()
        date.dateFormat = "yyyy-MM-dd HHmmss"
        let prefix = name.isEmpty ? "Codex 聊天" : String(name.prefix(80))
        let requested = folder.appendingPathComponent("\(prefix) \(date.string(from: Date())).pdf")
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let output = availableOutput(requested)
                let transcript = try capture(allowSingle: false, output: output, region: region,
                                             expectedPID: window.pid, validateWindow: {
                    guard let app = NSWorkspace.shared.frontmostApplication,
                          let current = ChatWindow.find(app: app),
                          current.id == window.id, current.bounds == window.bounds else {
                        throw ExportError("捕获期间 Codex 窗口发生变化。")
                    }
                }, progress: { message in
                    DispatchQueue.main.async { self.state.title = message }
                })
                let pages = try transcript.write(output)
                DispatchQueue.main.async { self.finished(output: output, pages: pages) }
            } catch {
                DispatchQueue.main.async {
                    self.running = false
                    self.status.button?.appearsDisabled = false
                    self.state.title = "导出已中断"
                    self.show("导出已中断", error.localizedDescription)
                }
            }
        }
    }

    private func finished(output: URL, pages: Int) {
        running = false
        status.button?.appearsDisabled = false
        recent = output
        state.title = "已导出 \(pages) 页"
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
            let content = UNMutableNotificationContent()
            content.title = "ChatFrame 已导出"
            content.body = output.lastPathComponent
            content.userInfo = ["path": output.path]
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if let path = response.notification.request.content.userInfo["path"] as? String {
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
        }
        completionHandler()
    }

    private func show(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        NSApp.activate()
        alert.runModal()
    }
}

let menuApplication = NSApplication.shared
menuApplication.setActivationPolicy(.accessory)
let menuDelegate = MenuApp()
menuApplication.delegate = menuDelegate
menuApplication.run()
