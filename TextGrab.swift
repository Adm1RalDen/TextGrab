// TextGrab — фонова програма в рядку меню.
// Натисніть комбінацію клавіш, виділіть область екрана — текст або вміст QR-коду
// з неї опиниться в буфері обміну.
//
// Для перевірки розпізнавання без інтерфейсу:  TextGrab image.png

import AppKit
import Carbon.HIToolbox
import ServiceManagement
import Vision

// MARK: - Розпізнавання

enum OCRError: Error { case cannotOpenImage }

struct Recognition {
    var text: String
    var isQRCode: Bool
}

func recognize(in imageURL: URL) throws -> Recognition {
    guard let image = NSImage(contentsOf: imageURL),
          let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    else { throw OCRError.cannotOpenImage }

    let textRequest = VNRecognizeTextRequest()
    textRequest.recognitionLevel = .accurate
    textRequest.usesLanguageCorrection = true

    // Українська та англійська; залишаємо лише ті, які підтримує ця версія macOS.
    let preferred = ["uk-UA", "en-US"]
    if let supported = try? textRequest.supportedRecognitionLanguages() {
        let languages = preferred.filter(supported.contains)
        if !languages.isEmpty { textRequest.recognitionLanguages = languages }
    }

    let codeRequest = VNDetectBarcodesRequest()
    codeRequest.symbologies = [.qr]

    try VNImageRequestHandler(cgImage: cgImage, options: [:]).perform([textRequest, codeRequest])

    // QR-код має пріоритет: розпізнавання тексту поверх коду дає лише сміття.
    let payloads = (codeRequest.results ?? []).compactMap { $0.payloadStringValue }
    if !payloads.isEmpty {
        return Recognition(text: payloads.joined(separator: "\n"), isQRCode: true)
    }

    let lines = (textRequest.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    return Recognition(text: lines.joined(separator: "\n"), isQRCode: false)
}

// MARK: - Комбінація клавіш

struct Shortcut: Equatable {
    var keyCode: UInt32
    var carbonModifiers: UInt32
    var display: String

    /// Типова комбінація: ⇧⌘2
    static let standard = Shortcut(keyCode: UInt32(kVK_ANSI_2),
                                   carbonModifiers: UInt32(cmdKey | shiftKey),
                                   display: "⇧⌘2")

    static func load() -> Shortcut {
        let defaults = UserDefaults.standard
        guard let display = defaults.string(forKey: "shortcutDisplay") else { return .standard }
        return Shortcut(keyCode: UInt32(defaults.integer(forKey: "shortcutKeyCode")),
                        carbonModifiers: UInt32(defaults.integer(forKey: "shortcutModifiers")),
                        display: display)
    }

    func save() {
        let defaults = UserDefaults.standard
        defaults.set(Int(keyCode), forKey: "shortcutKeyCode")
        defaults.set(Int(carbonModifiers), forKey: "shortcutModifiers")
        defaults.set(display, forKey: "shortcutDisplay")
    }

    private static let specialKeys: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]

    init(keyCode: UInt32, carbonModifiers: UInt32, display: String) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
        self.display = display
    }

    /// Створює комбінацію з натискання клавіш; nil, якщо вона не годиться як глобальна.
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let special = Shortcut.specialKeys[Int(event.keyCode)]
        let isFunctionKey = special?.hasPrefix("F") == true
        // Без ⌘, ⌃ чи ⌥ комбінація перехоплювала б звичайний набір тексту.
        guard isFunctionKey || !flags.intersection([.command, .control, .option]).isEmpty else { return nil }

        var carbon = 0
        var symbols = ""
        if flags.contains(.control) { carbon |= controlKey; symbols += "⌃" }
        if flags.contains(.option) { carbon |= optionKey; symbols += "⌥" }
        if flags.contains(.shift) { carbon |= shiftKey; symbols += "⇧" }
        if flags.contains(.command) { carbon |= cmdKey; symbols += "⌘" }

        let key = special ?? (event.characters(byApplyingModifiers: []) ?? "?").uppercased()
        self.init(keyCode: UInt32(event.keyCode), carbonModifiers: UInt32(carbon), display: symbols + key)
    }
}

/// Глобальна гаряча клавіша через Carbon — не потребує дозволу «Універсальний доступ».
final class HotKeyCenter {
    static var action: (() -> Void)?
    private var hotKeyRef: EventHotKeyRef?

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            HotKeyCenter.action?()
            return noErr
        }, 1, &spec, nil, nil)
    }

    func unregister() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        hotKeyRef = nil
    }

    /// Повертає false, якщо комбінацію вже зайняла система чи інша програма.
    @discardableResult
    func register(_ shortcut: Shortcut) -> Bool {
        unregister()
        let id = EventHotKeyID(signature: OSType(0x5447_5242), id: 1)  // 'TGRB'
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.carbonModifiers, id,
                                         GetApplicationEventTarget(), 0, &hotKeyRef)
        return status == noErr
    }
}

// MARK: - Вікно запису комбінації

final class ShortcutRecorder: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var monitor: Any?
    private var completion: ((Shortcut?) -> Void)?

    func record(current: Shortcut, completion: @escaping (Shortcut?) -> Void) {
        guard window == nil else { window?.makeKeyAndOrderFront(nil); return }
        self.completion = completion

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 130),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Комбінація клавіш"
        window.isReleasedWhenClosed = false
        window.delegate = self

        let title = NSTextField(labelWithString: "Натисніть нову комбінацію клавіш")
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        let hint = NSTextField(labelWithString:
            "Зараз: \(current.display).  Потрібна ⌘, ⌃ або ⌥.  Esc — скасувати.")
        hint.textColor = .secondaryLabelColor
        let stack = NSStackView(views: [title, hint])
        stack.orientation = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        if let content = window.contentView {
            content.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.centerXAnchor.constraint(equalTo: content.centerXAnchor),
                stack.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            ])
        }

        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if event.keyCode == UInt16(kVK_Escape), flags.isDisjoint(with: [.command, .control, .option]) {
                self.finish(nil)
            } else if let shortcut = Shortcut(event: event) {
                self.finish(shortcut)
            } else {
                NSSound.beep()
            }
            return nil
        }

        self.window = window
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func finish(_ shortcut: Shortcut?) {
        guard let completion else { return }
        self.completion = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        window?.delegate = nil
        window?.close()
        window = nil
        completion(shortcut)
    }

    func windowWillClose(_ notification: Notification) { finish(nil) }
}

// MARK: - Спливне сповіщення

final class HUD {
    private var panel: NSPanel?
    private var generation = 0

    func show(title: String, detail: String) {
        panel?.orderOut(nil)
        generation += 1
        let current = generation

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        let stack = NSStackView(views: [titleLabel])
        if !detail.isEmpty {
            let detailLabel = NSTextField(wrappingLabelWithString: detail)
            detailLabel.font = .systemFont(ofSize: 12)
            detailLabel.textColor = .secondaryLabelColor
            detailLabel.maximumNumberOfLines = 3
            detailLabel.lineBreakMode = .byTruncatingTail
            detailLabel.preferredMaxLayoutWidth = 320
            stack.addArrangedSubview(detailLabel)
        }
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 12, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let background = NSVisualEffectView()
        background.material = .hudWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 12
        background.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: background.topAnchor),
            stack.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 352),
        ])

        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .transient]
        panel.contentView = background
        panel.setContentSize(background.fittingSize)

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: visible.midX - panel.frame.width / 2,
                                         y: visible.maxY - panel.frame.height - 24))
        }
        panel.orderFrontRegardless()
        self.panel = panel

        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
            guard let self, self.generation == current else { return }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.3
                panel.animator().alphaValue = 0
            }, completionHandler: {
                if self.generation == current { panel.orderOut(nil) }
            })
        }
    }
}

// MARK: - Програма

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let captureItem = NSMenuItem(title: "", action: #selector(capture), keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "Запускати під час входу",
                                       action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
    private let hotKeys = HotKeyCenter()
    private let recorder = ShortcutRecorder()
    private let hud = HUD()
    private var shortcut = Shortcut.load()
    private var isCapturing = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "text.viewfinder",
                                           accessibilityDescription: "TextGrab")

        let menu = NSMenu()
        menu.delegate = self
        let changeItem = NSMenuItem(title: "Змінити комбінацію клавіш…",
                                    action: #selector(changeShortcut), keyEquivalent: "")
        for item in [captureItem, changeItem, loginItem] { item.target = self }
        menu.addItem(captureItem)
        menu.addItem(.separator())
        menu.addItem(changeItem)
        menu.addItem(loginItem)
        let updateItem = NSMenuItem(title: "Перевірити оновлення…", action: #selector(Updater.checkNow), keyEquivalent: "")
        updateItem.target = Updater.shared
        menu.addItem(updateItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Вийти", action: #selector(NSApplication.terminate(_:)),
                                keyEquivalent: "q"))
        statusItem.menu = menu
        Updater.shared.start()

        HotKeyCenter.action = { [weak self] in self?.capture() }
        if hotKeys.register(shortcut) {
            hud.show(title: "TextGrab працює", detail: "Натисніть \(shortcut.display), щоб виділити область.")
        } else {
            hud.show(title: "Комбінація \(shortcut.display) зайнята",
                     detail: "Виберіть іншу в меню TextGrab у рядку меню.")
        }
        refreshMenu()
    }

    func menuWillOpen(_ menu: NSMenu) { refreshMenu() }

    private func refreshMenu() {
        captureItem.title = "Розпізнати текст або QR-код   \(shortcut.display)"
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    // MARK: Захоплення

    @objc private func capture() {
        guard !isCapturing else { return }
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()
            askForScreenRecordingPermission()
            return
        }
        isCapturing = true

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("textgrab-\(UUID().uuidString).png")
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        task.arguments = ["-i", "-x", url.path]  // -i: виділення мишею, -x: без звуку
        task.terminationHandler = { [weak self] _ in
            // Файлу немає — користувач натиснув Esc.
            var result: Result<Recognition, Error>?
            if FileManager.default.fileExists(atPath: url.path) {
                result = Result { try recognize(in: url) }
                try? FileManager.default.removeItem(at: url)
            }
            DispatchQueue.main.async { self?.finishCapture(result) }
        }
        do {
            try task.run()
        } catch {
            isCapturing = false
            hud.show(title: "Не вдалося почати виділення", detail: error.localizedDescription)
        }
    }

    private func finishCapture(_ result: Result<Recognition, Error>?) {
        isCapturing = false
        switch result {
        case nil:
            break
        case .success(let found) where found.text.isEmpty:
            hud.show(title: "Текст не знайдено", detail: "")
        case .success(let found):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(found.text, forType: .string)
            hud.show(title: found.isQRCode ? "QR-код скопійовано" : "Текст скопійовано", detail: found.text)
        case .failure(let error):
            hud.show(title: "Помилка розпізнавання", detail: error.localizedDescription)
        }
    }

    private func askForScreenRecordingPermission() {
        let alert = NSAlert()
        alert.messageText = "Потрібен дозвіл на запис екрана"
        alert.informativeText = "Увімкніть TextGrab у «Системні параметри → Приватність і безпека → "
            + "Запис екрана й системного аудіо», а потім перезапустіть програму."
        alert.addButton(withTitle: "Відкрити параметри")
        alert.addButton(withTitle: "Пізніше")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Налаштування

    @objc private func changeShortcut() {
        // Поки триває запис, стара комбінація не має спрацьовувати.
        hotKeys.unregister()
        recorder.record(current: shortcut) { [weak self] new in
            guard let self else { return }
            if let new, new != self.shortcut {
                if self.hotKeys.register(new) {
                    self.shortcut = new
                    new.save()
                    self.hud.show(title: "Нова комбінація: \(new.display)", detail: "")
                } else {
                    self.hotKeys.register(self.shortcut)
                    self.hud.show(title: "Комбінація \(new.display) зайнята",
                                  detail: "Залишено попередню: \(self.shortcut.display).")
                }
            } else {
                self.hotKeys.register(self.shortcut)
            }
            self.refreshMenu()
        }
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            hud.show(title: "Не вдалося змінити автозапуск", detail: error.localizedDescription)
        }
        refreshMenu()
    }
}

// MARK: - Запуск

if let path = CommandLine.arguments.dropFirst().first, !path.hasPrefix("-") {
    do {
        let found = try recognize(in: URL(fileURLWithPath: path))
        print(found.isQRCode ? "[QR] \(found.text)" : found.text)
        exit(0)
    } catch {
        FileHandle.standardError.write("Не вдалося розпізнати: \(error)\n".data(using: .utf8)!)
        exit(1)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
