// Оновлення з випусків GitHub: перевіряє останній випуск, завантажує .dmg,
// перевіряє підпис і замінює програму собою. Репозиторій: Adm1RalDen/<назва програми>.

import AppKit

final class Updater: NSObject {
    static let shared = Updater()

    private let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "App"
    private var repo: String { "Adm1RalDen/" + appName }
    private var current: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }
    private var busy = false
    private var declined: String?
    private var timer: Timer?

    /// Тиха перевірка після запуску і далі раз на добу.
    func start() {
        // Для перевірки без інтерфейсу: запуск із --auto-update одразу ставить знайдене оновлення.
        let auto = CommandLine.arguments.contains("--auto-update")
        DispatchQueue.main.asyncAfter(deadline: .now() + (auto ? 1 : 8)) { self.check(interactive: false, auto: auto) }
        timer = Timer.scheduledTimer(withTimeInterval: 24 * 3600, repeats: true) { [weak self] _ in
            self?.check(interactive: false, auto: false)
        }
    }

    /// Пункт меню «Перевірити оновлення…».
    @objc func checkNow() { check(interactive: true, auto: false) }

    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    private func alert(_ title: String, _ text: String, buttons: [String] = ["OK"]) -> Int {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        for b in buttons { a.addButton(withTitle: b) }
        return a.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    }

    private func check(interactive: Bool, auto: Bool) {
        guard !busy else { return }
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue(appName + "-Updater", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 15
        URLSession.shared.dataTask(with: req) { data, response, _ in
            var version: String?
            var asset: URL?
            if let data = data, (response as? HTTPURLResponse)?.statusCode == 200,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let tag = json["tag_name"] as? String {
                version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
                asset = (json["assets"] as? [[String: Any]] ?? [])
                    .first { ($0["name"] as? String)?.hasSuffix(".dmg") == true }
                    .flatMap { $0["browser_download_url"] as? String }.flatMap(URL.init(string:))
            }
            DispatchQueue.main.async {
                guard let v = version else {
                    if interactive { _ = self.alert("Не вдалося перевірити оновлення", "Немає з'єднання з GitHub або випусків ще немає.") }
                    return
                }
                guard Updater.isNewer(v, than: self.current), let url = asset else {
                    if interactive { _ = self.alert("У вас найновіша версія", "\(self.appName) \(self.current)") }
                    return
                }
                if auto { self.install(url, interactive: false); return }
                if !interactive && self.declined == v { return }
                let choice = self.alert("Доступна версія \(v)", "У вас \(self.appName) \(self.current). Оновити зараз? Програма перезапуститься.",
                                        buttons: ["Оновити", "Пізніше"])
                if choice == 0 { self.install(url, interactive: true) } else { self.declined = v }
            }
        }.resume()
    }

    @discardableResult
    private static func run(_ exe: String, _ args: [String]) -> (ok: Bool, err: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let err = Pipe()
        p.standardError = err
        p.standardOutput = Pipe()
        do { try p.run() } catch { return (false, error.localizedDescription) }
        let text = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        p.waitUntilExit()
        return (p.terminationStatus == 0, text)
    }

    private static func teamID(_ appPath: String) -> String? {
        run("/usr/bin/codesign", ["-dv", "--verbose=2", appPath]).err
            .split(separator: "\n").first { $0.hasPrefix("TeamIdentifier=") }.map { String($0.dropFirst(15)) }
    }

    private static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    private func install(_ url: URL, interactive: Bool) {
        busy = true
        let dest = Bundle.main.bundlePath
        let bundleName = (dest as NSString).lastPathComponent
        let pid = ProcessInfo.processInfo.processIdentifier
        URLSession.shared.downloadTask(with: url) { file, response, _ in
            func fail(_ text: String) {
                DispatchQueue.main.async {
                    self.busy = false
                    if interactive { _ = self.alert("Оновлення не встановлено", text) }
                }
            }
            guard let file = file, (response as? HTTPURLResponse)?.statusCode == 200 else { return fail("Не вдалося завантажити оновлення.") }
            let fm = FileManager.default
            let work = NSTemporaryDirectory() + "update-\(UUID().uuidString)"
            let dmg = work + "/update.dmg", mount = work + "/mnt", stage = work + "/" + bundleName
            try? fm.createDirectory(atPath: mount, withIntermediateDirectories: true)
            guard (try? fm.moveItem(at: file, to: URL(fileURLWithPath: dmg))) != nil else { return fail("Не вдалося зберегти оновлення.") }
            guard Updater.run("/usr/bin/hdiutil", ["attach", dmg, "-nobrowse", "-readonly", "-mountpoint", mount]).ok else {
                return fail("Не вдалося відкрити образ оновлення.")
            }
            let source = mount + "/" + bundleName
            let copied = fm.fileExists(atPath: source) && Updater.run("/usr/bin/ditto", [source, stage]).ok
            Updater.run("/usr/bin/hdiutil", ["detach", mount, "-force"])
            guard copied else { return fail("В образі немає \(bundleName).") }
            // Нова версія має бути цілою і підписаною тим самим розробником, що й ця.
            guard Updater.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", stage]).ok else {
                return fail("Підпис оновлення пошкоджений — встановлення скасовано.")
            }
            if let mine = Updater.teamID(dest), mine != "not set", Updater.teamID(stage) != mine {
                return fail("Оновлення підписане іншим розробником — встановлення скасовано.")
            }
            guard fm.isWritableFile(atPath: dest), fm.isWritableFile(atPath: (dest as NSString).deletingLastPathComponent) else {
                NSWorkspace.shared.open(URL(fileURLWithPath: dmg))
                return fail("Немає права замінити програму в цій папці. Образ відкрито — перетягніть програму в «Програми» вручну.")
            }
            let q = Updater.quote
            let script = "while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done; "
                + "rm -rf \(q(dest + ".old")); mv \(q(dest)) \(q(dest + ".old")) && /usr/bin/ditto \(q(stage)) \(q(dest)) "
                + "&& rm -rf \(q(dest + ".old")) \(q(work)); /usr/bin/open \(q(dest))"
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", "(\(script)) >/dev/null 2>&1 &"]
            guard (try? p.run()) != nil else { return fail("Не вдалося запустити встановлення.") }
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }.resume()
    }
}
