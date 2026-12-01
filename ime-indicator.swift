// IME Indicator for macOS
// Shows [A] / [あ] next to the text caret depending on the current input source.
// The badge is shown only while a text input field has the keyboard focus.
//
// Build:  bash build-app.sh   (makes IMEIndicator.app)
//   or:   swiftc -O ime-indicator.swift -o ime-indicator && ./ime-indicator
// Settings: ~/Library/Application Support/IMEIndicator/config.json (created on first run)
//           Menu bar icon -> "設定を再読み込み" applies changes without restarting.

import ApplicationServices
import Carbon
import Cocoa

// MARK: - Config

struct Config: Codable {
    var width: Double = 34
    var height: Double = 24
    var fontName: String = "HiraginoSans-W6"
    var fontSize: Double = 13
    var opacity: Double = 0.92
    var cornerRadius: Double = 4
    var onText: String = "あ"
    var offText: String = "A"
    var onBackColor: String = "#0066CC"
    var offBackColor: String = "#5A5A5A"
    var textColor: String = "#FFFFFF"
    var hideAfterSeconds: Double = 3
    var offsetX: Double = 2
    var offsetY: Double = 2
    /// Show the badge only while a text input field has the focus.
    var hideWhenNotTextInput: Bool = true
    /// When the app cannot tell whether the focus is a text field (no Accessibility
    /// permission, some Chrome/Electron pages ...): true = show, false = hide.
    var showWhenUnknown: Bool = true
    /// Ask Chrome / Electron apps to expose their accessibility tree, so that text
    /// fields inside web pages can be recognized.
    var enableWebAccessibility: Bool = true
    /// How often the input source, the focused field and the caret position are checked
    /// (seconds, clamped to 0.02 ... 2.0). Larger = lighter on CPU/battery, but the badge reacts later.
    var updateIntervalSeconds: Double = 0.05
    /// Write a trace of show/hide decisions to debug.log (next to config.json) for troubleshooting.
    var debugLog: Bool = false
    /// Input source IDs containing any of these words are treated as "あ" ...
    var kanaKeywords: [String] = ["japanese", "kotoeri", "hiragana", "katakana", "kana", "mozc", "atok"]
    /// ... unless they also contain one of these (checked first).
    var alphaKeywords: [String] = ["roman", "eisu", "alphanumeric", "keylayout"]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Config()
        width = try c.decodeIfPresent(Double.self, forKey: .width) ?? d.width
        height = try c.decodeIfPresent(Double.self, forKey: .height) ?? d.height
        fontName = try c.decodeIfPresent(String.self, forKey: .fontName) ?? d.fontName
        fontSize = try c.decodeIfPresent(Double.self, forKey: .fontSize) ?? d.fontSize
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? d.opacity
        cornerRadius = try c.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? d.cornerRadius
        onText = try c.decodeIfPresent(String.self, forKey: .onText) ?? d.onText
        offText = try c.decodeIfPresent(String.self, forKey: .offText) ?? d.offText
        onBackColor = try c.decodeIfPresent(String.self, forKey: .onBackColor) ?? d.onBackColor
        offBackColor = try c.decodeIfPresent(String.self, forKey: .offBackColor) ?? d.offBackColor
        textColor = try c.decodeIfPresent(String.self, forKey: .textColor) ?? d.textColor
        hideAfterSeconds = try c.decodeIfPresent(Double.self, forKey: .hideAfterSeconds) ?? d.hideAfterSeconds
        offsetX = try c.decodeIfPresent(Double.self, forKey: .offsetX) ?? d.offsetX
        offsetY = try c.decodeIfPresent(Double.self, forKey: .offsetY) ?? d.offsetY
        hideWhenNotTextInput = try c.decodeIfPresent(Bool.self, forKey: .hideWhenNotTextInput) ?? d.hideWhenNotTextInput
        showWhenUnknown = try c.decodeIfPresent(Bool.self, forKey: .showWhenUnknown) ?? d.showWhenUnknown
        enableWebAccessibility = try c.decodeIfPresent(Bool.self, forKey: .enableWebAccessibility) ?? d.enableWebAccessibility
        updateIntervalSeconds = try c.decodeIfPresent(Double.self, forKey: .updateIntervalSeconds) ?? d.updateIntervalSeconds
        debugLog = try c.decodeIfPresent(Bool.self, forKey: .debugLog) ?? d.debugLog
        kanaKeywords = try c.decodeIfPresent([String].self, forKey: .kanaKeywords) ?? d.kanaKeywords
        alphaKeywords = try c.decodeIfPresent([String].self, forKey: .alphaKeywords) ?? d.alphaKeywords
    }
}

func configURL() -> URL {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    return base.appendingPathComponent("IMEIndicator/config.json")
}

func loadConfig() -> Config {
    let url = configURL()
    let fm = FileManager.default
    if fm.fileExists(atPath: url.path) {
        do {
            let data = try Data(contentsOf: url)
            return try JSONDecoder().decode(Config.self, from: data)
        } catch {
            NSLog("IMEIndicator: failed to read config, using defaults: \(error)")
            return Config()
        }
    }
    let cfg = Config()
    do {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        try enc.encode(cfg).write(to: url)
    } catch {
        NSLog("IMEIndicator: failed to write default config: \(error)")
    }
    return cfg
}

func parseColor(_ hex: String, fallback: NSColor) -> NSColor {
    var s = hex.trimmingCharacters(in: .whitespaces)
    if s.hasPrefix("#") { s.removeFirst() }
    guard s.count == 6, let v = UInt32(s, radix: 16) else { return fallback }
    return NSColor(
        calibratedRed: CGFloat((v >> 16) & 0xFF) / 255,
        green: CGFloat((v >> 8) & 0xFF) / 255,
        blue: CGFloat(v & 0xFF) / 255,
        alpha: 1
    )
}

// MARK: - Input source

func currentInputSourceText() -> String {
    guard let src = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return "" }
    var s = ""
    if let p = TISGetInputSourceProperty(src, kTISPropertyInputSourceID) {
        s += Unmanaged<CFString>.fromOpaque(p).takeUnretainedValue() as String
    }
    if let p = TISGetInputSourceProperty(src, kTISPropertyInputModeID) {
        s += " " + (Unmanaged<CFString>.fromOpaque(p).takeUnretainedValue() as String)
    }
    return s.lowercased()
}

func isKanaMode(_ cfg: Config) -> Bool {
    let s = currentInputSourceText()
    if cfg.alphaKeywords.contains(where: { s.contains($0.lowercased()) }) { return false }
    return cfg.kanaKeywords.contains(where: { s.contains($0.lowercased()) })
}

// MARK: - Focus / caret

enum TextFocus {
    case yes // a text input field has the focus
    case no // something else has the focus (or nothing)
    case unknown // cannot tell (no permission, app does not expose accessibility)
}

struct FocusInfo {
    var state: TextFocus
    var element: AXUIElement?
}

final class FocusInspector {
    private let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]
    private var triedPIDs = Set<pid_t>()
    private var webAXEnabledPIDs = Set<pid_t>()

    private var chromiumCache = [pid_t: Bool]()
    private var enableLog = [pid_t: String]()

    /// True for Chrome-like browsers and Electron apps (VS Code, Slack ...),
    /// detected by the framework they bundle.
    func isChromiumBased(pid: pid_t) -> Bool {
        if let cached = chromiumCache[pid] { return cached }
        var result = false
        if let url = NSRunningApplication(processIdentifier: pid)?.bundleURL {
            let frameworks = url.appendingPathComponent("Contents/Frameworks").path
            if let items = try? FileManager.default.contentsOfDirectory(atPath: frameworks) {
                let keys = ["Electron Framework", "Chrome Framework", "Chromium Framework",
                            "Edge Framework", "Brave Browser Framework", "Vivaldi Framework",
                            "Opera Framework"]
                result = items.contains { name in keys.contains { name.contains($0) } }
            }
        }
        chromiumCache[pid] = result
        return result
    }

    /// Chrome / Electron only build their accessibility tree when asked.
    /// Done once per process, and only for Chromium-based apps.
    func enableWebAccessibility(pid: pid_t) {
        if pid == 0 || triedPIDs.contains(pid) { return }
        triedPIDs.insert(pid)
        guard isChromiumBased(pid: pid) else {
            enableLog[pid] = "skipped (not a Chromium/Electron app)"
            return
        }
        let app = AXUIElementCreateApplication(pid)
        let r1 = AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        let r2 = AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        if r1 == .success || r2 == .success { webAXEnabledPIDs.insert(pid) }
        enableLog[pid] = "AXManualAccessibility=\(r1.rawValue), AXEnhancedUserInterface=\(r2.rawValue)"
    }

    /// Forget which apps were already asked (used when the settings are reloaded).
    func resetWebAccessibility() {
        triedPIDs.removeAll()
        webAXEnabledPIDs.removeAll()
    }

    /// Finds the focused element: first through the frontmost app, then system-wide.
    /// (The system-wide query fails for some apps, the per-app query is more reliable.)
    private func focusedElement(pid: pid_t) -> (element: AXUIElement?, sawNoValue: Bool) {
        var sawNoValue = false
        if pid != 0 {
            let appEl = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(appEl, 0.2)
            var focused: CFTypeRef?
            let err = AXUIElementCopyAttributeValue(appEl, kAXFocusedUIElementAttribute as CFString, &focused)
            if err == .success, let f = focused { return ((f as! AXUIElement), false) }
            if err == .noValue { sawNoValue = true }
        }
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 0.2)
        var focused: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(sys, kAXFocusedUIElementAttribute as CFString, &focused)
        if err == .success, let f = focused { return ((f as! AXUIElement), false) }
        if err == .noValue { sawNoValue = true }
        return (nil, sawNoValue)
    }

    func inspect(pid: pid_t) -> FocusInfo {
        guard AXIsProcessTrusted() else { return FocusInfo(state: .unknown, element: nil) }
        let found = focusedElement(pid: pid)
        guard let element = found.element else {
            // "No focused element" is trustworthy for native apps. Chromium/Electron apps
            // may report it simply because their accessibility tree is not available.
            if found.sawNoValue && !isChromiumBased(pid: pid) {
                return FocusInfo(state: .no, element: nil)
            }
            return FocusInfo(state: .unknown, element: nil)
        }

        var roleRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef) == .success,
              let role = roleRef as? String
        else {
            return FocusInfo(state: .unknown, element: element)
        }

        // 1. Known text input roles.
        if textRoles.contains(role) { return FocusInfo(state: .yes, element: element) }

        // 2. Anything that has a text selection / caret (terminals, custom editors).
        var rangeRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success {
            return FocusInfo(state: .yes, element: element)
        }

        // 3. Editable web content (contenteditable).
        var editRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, "AXEditable" as CFString, &editRef) == .success,
           let editable = editRef as? Bool, editable
        {
            return FocusInfo(state: .yes, element: element)
        }

        // 4. A web page as a whole: only meaningful once its accessibility tree is on.
        if role == "AXWebArea" {
            var pid: pid_t = 0
            AXUIElementGetPid(element, &pid)
            return FocusInfo(state: webAXEnabledPIDs.contains(pid) ? .no : .unknown, element: element)
        }

        return FocusInfo(state: .no, element: element)
    }

    // MARK: Diagnostics

    private func describe(_ el: AXUIElement) -> [String] {
        func value(_ name: String) -> String {
            var v: CFTypeRef?
            let e = AXUIElementCopyAttributeValue(el, name as CFString, &v)
            if e != .success { return "(error \(e.rawValue))" }
            if let v = v { return String(describing: v) }
            return "nil"
        }
        return [
            "    role: \(value(kAXRoleAttribute))",
            "    subrole: \(value(kAXSubroleAttribute))",
            "    selectedTextRange: \(value(kAXSelectedTextRangeAttribute))",
            "    AXEditable: \(value("AXEditable"))",
        ]
    }

    /// Human-readable report of what the app sees for the frontmost app's focus.
    func diagnose(pid: pid_t) -> String {
        var lines: [String] = []
        let trusted = AXIsProcessTrusted()
        lines.append("accessibility trusted: \(trusted)")
        let front = NSWorkspace.shared.frontmostApplication
        lines.append("frontmost app: \(front?.localizedName ?? "?") (\(front?.bundleIdentifier ?? "?")) pid=\(pid)")
        if !trusted {
            lines.append("-> アクセシビリティが許可されていません。許可後、アプリを再起動してください。")
            return lines.joined(separator: "\n")
        }

        if pid != 0 {
            let appEl = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(appEl, 0.3)
            var f: CFTypeRef?
            let e = AXUIElementCopyAttributeValue(appEl, kAXFocusedUIElementAttribute as CFString, &f)
            lines.append("focused element via app: error=\(e.rawValue)")
            if e == .success, let f = f { lines += describe(f as! AXUIElement) }
        }

        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 0.3)
        var g: CFTypeRef?
        let e2 = AXUIElementCopyAttributeValue(sys, kAXFocusedUIElementAttribute as CFString, &g)
        lines.append("focused element via system-wide: error=\(e2.rawValue)")
        if e2 == .success, let g = g { lines += describe(g as! AXUIElement) }

        let info = inspect(pid: pid)
        lines.append("judgement: \(info.state)")
        if pid != 0 {
            let appEl = AXUIElementCreateApplication(pid)
            var w: CFTypeRef?
            let we = AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute as CFString, &w)
            lines.append("focused window via app: error=\(we.rawValue)")
        }
        lines.append("chromium/electron based: \(isChromiumBased(pid: pid))")
        lines.append("web accessibility request: \(enableLog[pid] ?? "not sent")")
        lines.append("web accessibility accepted: \(webAXEnabledPIDs.contains(pid))")
        return lines.joined(separator: "\n")
    }
}

/// Caret rectangle in AX (top-left origin) screen coordinates, or nil if unavailable.
func caretRect(of element: AXUIElement?) -> CGRect? {
    guard let element = element else { return nil }

    var rangeRef: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
          let range = rangeRef else { return nil }

    var boundsRef: CFTypeRef?
    guard AXUIElementCopyParameterizedAttributeValue(
        element, kAXBoundsForRangeParameterizedAttribute as CFString, range, &boundsRef
    ) == .success,
        let b = boundsRef else { return nil }

    var rect = CGRect.zero
    guard AXValueGetValue(b as! AXValue, .cgRect, &rect) else { return nil }
    // Some apps (VS Code ...) answer with an empty rectangle such as (0, 1080, 0, 0).
    if rect.height <= 0.5 { return nil }
    return rect
}

/// Position and size of the focused element itself, in AX (top-left origin) coordinates.
func elementFrame(of element: AXUIElement?) -> CGRect? {
    guard let element = element else { return nil }
    var posRef: CFTypeRef?
    var sizeRef: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
          AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
          let p = posRef, let s = sizeRef else { return nil }
    var point = CGPoint.zero
    var size = CGSize.zero
    guard AXValueGetValue(p as! AXValue, .cgPoint, &point),
          AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
    return CGRect(origin: point, size: size)
}

// MARK: - Badge view

final class BadgeView: NSView {
    var text = ""
    var background = NSColor.gray
    var foreground = NSColor.white
    var font = NSFont.boldSystemFont(ofSize: 13)
    var radius: CGFloat = 4

    override func draw(_: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
        background.setFill()
        path.fill()
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: foreground]
        let str = text as NSString
        let size = str.size(withAttributes: attrs)
        str.draw(at: NSPoint(x: (bounds.width - size.width) / 2,
                             y: (bounds.height - size.height) / 2),
                 withAttributes: attrs)
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var config = loadConfig()
    var panel: NSPanel!
    var badge: BadgeView!
    var statusItem: NSStatusItem!
    var axStatusItem: NSMenuItem!
    var timer: Timer?
    let inspector = FocusInspector()

    var onColor = NSColor.blue
    var offColor = NSColor.gray

    var lastState = -1
    var lastPID: pid_t = 0
    var lastX = CGFloat.nan
    var lastY = CGFloat.nan
    var lastActivity = Date()

    func applicationDidFinishLaunching(_: Notification) {
        // Ask for Accessibility permission (needed to find the caret and the focused field).
        let opts = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)

        // Start each run with a fresh debug log.
        try? FileManager.default.removeItem(
            at: configURL().deletingLastPathComponent().appendingPathComponent("debug.log")
        )

        setupPanel()
        setupStatusItem()
        applyConfig() // also starts the update timer
    }

    /// (Re)starts the timer that drives tick(), using the configured interval.
    func restartTimer() {
        timer?.invalidate()
        let interval = max(0.02, min(2.0, config.updateIntervalSeconds))
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func setupPanel() {
        panel = NSPanel(contentRect: .zero,
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered,
                        defer: false)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        badge = BadgeView(frame: .zero)
        panel.contentView = badge
    }

    func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "A"
        let menu = NSMenu()
        menu.delegate = self
        axStatusItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        axStatusItem.isEnabled = false
        menu.addItem(axStatusItem)
        menu.addItem(NSMenuItem(title: "アクセシビリティ設定を開く", action: #selector(openAccessibilitySettings), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "設定ファイルを開く", action: #selector(openConfig), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "設定を再読み込み", action: #selector(reloadConfig), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "診断情報を取得（5秒後）", action: #selector(runDiagnostics), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "終了", action: #selector(quit), keyEquivalent: "q"))
        for item in menu.items {
            item.target = self
        }
        updateAXStatus()
        statusItem.menu = menu
    }

    func applyConfig() {
        onColor = parseColor(config.onBackColor, fallback: NSColor(calibratedRed: 0, green: 0.4, blue: 0.8, alpha: 1))
        offColor = parseColor(config.offBackColor, fallback: NSColor(calibratedWhite: 0.35, alpha: 1))
        badge.foreground = parseColor(config.textColor, fallback: .white)
        badge.font = NSFont(name: config.fontName, size: CGFloat(config.fontSize))
            ?? NSFont.boldSystemFont(ofSize: CGFloat(config.fontSize))
        badge.radius = CGFloat(config.cornerRadius)
        panel.setContentSize(NSSize(width: config.width, height: config.height))
        panel.alphaValue = CGFloat(max(0.1, min(1.0, config.opacity)))
        lastState = -1 // force redraw
        lastActivity = Date()
        restartTimer()
    }

    @objc func openConfig() {
        _ = loadConfig() // make sure the file exists
        NSWorkspace.shared.open(configURL())
    }

    @objc func reloadConfig() {
        config = loadConfig()
        inspector.resetWebAccessibility()
        applyConfig()
    }

    var lastLogSignature = ""

    /// Appends a line to debug.log when `signature` differs from the previous entry.
    func debugLog(_ signature: String, _ detail: @autoclosure () -> String) {
        guard config.debugLog, signature != lastLogSignature else { return }
        lastLogSignature = signature
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(signature) \(detail())\n"
        guard let data = line.data(using: .utf8) else { return }
        let url = configURL().deletingLastPathComponent().appendingPathComponent("debug.log")
        if let handle = try? FileHandle(forWritingTo: url) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }

    func menuNeedsUpdate(_: NSMenu) {
        updateAXStatus()
    }

    func updateAXStatus() {
        axStatusItem.title = AXIsProcessTrusted()
            ? "アクセシビリティ: 許可済み"
            : "⚠ アクセシビリティ: 未許可（入力欄を判定できません）"
    }

    @objc func openAccessibilitySettings() {
        let opts = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Waits 5 seconds (so the user can click into the field to test), then shows
    /// what the app sees and copies it to the clipboard.
    @objc func runDiagnostics() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self = self else { return }
            let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
            var text = self.inspector.diagnose(pid: pid)
            let info = self.inspector.inspect(pid: pid)
            text += "\n--- position ---"
            text += "\ncaret rect: \(String(describing: caretRect(of: info.element)))"
            text += "\nelement frame: \(String(describing: elementFrame(of: info.element)))"
            text += "\nscreens: \(NSScreen.screens.map { $0.frame })"
            text += "\nmouse: \(NSEvent.mouseLocation)"
            text += "\npanel visible: \(self.panel.isVisible), frame: \(self.panel.frame)"
            text += "\nconfig: hideWhenNotTextInput=\(self.config.hideWhenNotTextInput)"
            text += " showWhenUnknown=\(self.config.showWhenUnknown)"
            text += " hideAfterSeconds=\(self.config.hideAfterSeconds)"
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "診断情報（クリップボードにコピー済み）"
            alert.informativeText = text
            alert.runModal()
        }
    }

    @objc func quit() {
        NSApplication.shared.terminate(nil)
    }

    func tick() {
        let kana = isKanaMode(config)
        let state = kana ? 1 : 0
        let text = kana ? config.onText : config.offText

        if state != lastState || badge.text != text {
            badge.text = text
            badge.background = kana ? onColor : offColor
            badge.needsDisplay = true
            statusItem.button?.title = text
        }

        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
        if config.enableWebAccessibility { inspector.enableWebAccessibility(pid: pid) }

        // Is the focus on a text input field?
        let info = inspector.inspect(pid: pid)
        if config.hideWhenNotTextInput {
            let hide: Bool
            switch info.state {
            case .yes: hide = false
            case .no: hide = true
            case .unknown: hide = !config.showWhenUnknown
            }
            if hide {
                debugLog("hide-not-text-input state=\(info.state) pid=\(pid)",
                         "app=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?")")
                if panel.isVisible { panel.orderOut(nil) }
                // Start the display timer afresh when the focus returns to a text field.
                lastState = state
                lastPID = pid
                lastX = CGFloat.nan
                lastActivity = Date()
                return
            }
        }

        let w = CGFloat(config.width)
        let h = CGFloat(config.height)
        // Default: follow the mouse pointer (no caret available, no permission ...).
        let mouse = NSEvent.mouseLocation
        var origin = NSPoint(x: mouse.x + 16 + CGFloat(config.offsetX),
                             y: mouse.y - 20 - CGFloat(config.offsetY) - h)
        var source = "mouse"
        let caret = caretRect(of: info.element)
        let frame = elementFrame(of: info.element)

        // Where to put the badge, best first: the caret itself, then the field's own
        // position when the field is small (single-line fields; VS Code's hidden textarea,
        // which sits at the caret), then the mouse pointer.
        var candidates: [(name: String, rect: CGRect)] = []
        if let r = caret { candidates.append((name: "caret", rect: r)) }
        if let f = frame, f.height > 0, f.height <= 80 { candidates.append((name: "element-frame", rect: f)) }

        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        for c in candidates {
            let candidate = NSPoint(x: c.rect.minX + CGFloat(config.offsetX),
                                    y: primaryHeight - c.rect.maxY - CGFloat(config.offsetY) - h)
            // Ignore positions that are not on any screen (some apps report odd rectangles).
            let box = CGRect(x: candidate.x, y: candidate.y, width: w, height: h)
            if NSScreen.screens.contains(where: { $0.frame.intersects(box) }) {
                origin = candidate
                source = c.name
                break
            }
        }

        // Keep inside the screen.
        let probe = NSPoint(x: origin.x, y: origin.y + h)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(probe) }) ?? NSScreen.main {
            let vf = screen.visibleFrame
            if origin.x + w > vf.maxX { origin.x = vf.maxX - w }
            if origin.x < vf.minX { origin.x = vf.minX }
            if origin.y < vf.minY { origin.y += h + 24 }
            if origin.y + h > vf.maxY { origin.y = vf.maxY - h }
        }

        // Activity = input source change, app change, or caret/pointer movement.
        if state != lastState || pid != lastPID ||
            lastX.isNaN || abs(origin.x - lastX) > 3 || abs(origin.y - lastY) > 3
        {
            lastActivity = Date()
        }
        lastState = state
        lastPID = pid
        lastX = origin.x
        lastY = origin.y

        if config.hideAfterSeconds > 0,
           Date().timeIntervalSince(lastActivity) > config.hideAfterSeconds
        {
            debugLog("hide-timeout pid=\(pid)", "")
            if panel.isVisible { panel.orderOut(nil) }
            return
        }

        debugLog("show source=\(source) state=\(info.state) pid=\(pid)",
                 "caret=\(String(describing: caret)) frame=\(String(describing: frame)) origin=\(origin) mouse=\(mouse)")
        panel.setFrameOrigin(origin)
        if !panel.isVisible { panel.orderFrontRegardless() }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
