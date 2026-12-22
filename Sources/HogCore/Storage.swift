import CoreServices
import Foundation

/// Something that takes disk space and comes back by itself or with one command.
public struct Junk: Identifiable, Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case folder
        case simulator, runtime
        case dockerImages, dockerCache
    }

    public let kind: Kind
    /// Path, or the identifier the tool knows it by.
    public let id: String
    public let title: String
    public let detail: String
    public var bytes: Int64
    /// When it was last touched, if known.
    public var used: Date?
    /// Why it must stay for now.
    public var busy: String?
}

public struct JunkSection: Identifiable, Sendable, Equatable {
    public var id: String { title }
    public let title: String
    /// What happens after removal.
    public let note: String
    public var items: [Junk]
    public var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
}

/// Apple's tools for simulators. The Command Line Tools may be chosen in the system instead of Xcode, and they have no simctl.
public enum Simctl {
    private static let environment: [String: String] = {
        let xcode = LSCopyApplicationURLsForBundleIdentifier("com.apple.dt.Xcode" as CFString, nil)?.takeRetainedValue() as? [URL]
        return xcode?.first.map { ["DEVELOPER_DIR": $0.path + "/Contents/Developer"] } ?? [:]
    }()

    @discardableResult
    public static func run(_ args: [String], timeout: TimeInterval = 60) -> (status: Int32, out: String, err: String) {
        guard !environment.isEmpty else { return (-1, "", "Xcode не найден") }
        return Shell.run("/usr/bin/xcrun", ["simctl"] + args, timeout: timeout, extra: environment)
    }
}

public enum Storage {
    /// Smaller things are not worth a line.
    static let least: Int64 = 50 << 20
    static let old: TimeInterval = 30 * 86400

    // MARK: Known caches

    /// Folder in the home, title, and whether its subfolders are listed one by one.
    private static let known: [(path: String, title: String, detail: String, each: Bool)] = [
        ("Library/Developer/Xcode/DerivedData", "Сборки Xcode", "промежуточные файлы сборки", true),
        ("Library/Developer/Xcode/iOS DeviceSupport", "Отладка на iPhone", "появится снова, когда подключите телефон", true),
        ("Library/Developer/CoreSimulator/Caches", "Кэш симуляторов", "", false),
        (".gradle/caches", "Gradle", "библиотеки для сборки Android", false),
        (".npm/_cacache", "npm", "скачанные пакеты", false),
        ("Library/Caches/Yarn", "Yarn", "скачанные пакеты", false),
        (".bun/install/cache", "Bun", "скачанные пакеты", false),
        ("Library/Caches/CocoaPods", "CocoaPods", "скачанные библиотеки", false),
        ("Library/Caches/org.swift.swiftpm", "Swift", "скачанные библиотеки", false),
        ("Library/Caches/Homebrew", "Homebrew", "скачанные установщики", false),
        ("Library/Caches/pip", "Python, pip", "скачанные пакеты", false),
        ("Library/Caches/ms-playwright", "Playwright", "браузеры для тестов", false),
        ("Library/Caches/Google/AndroidStudio", "Android Studio", "кэш редактора", false),
        (".cargo/registry", "Rust, Cargo", "скачанные библиотеки", false),
        ("Library/Caches/go-build", "Go", "промежуточные файлы сборки", false),
    ]

    public static func caches(home: String = NSHomeDirectory(), running: [ProcInfo] = []) -> JunkSection {
        let names = Set(running.map(\.name)), xcode = names.contains("Xcode") || names.contains("xcodebuild")
        let gradle = running.contains { $0.name.lowercased().contains("gradle") }
        var items: [Junk] = []
        for k in known {
            let folder = home + "/" + k.path
            guard isRealFolder(folder) else { continue }
            let busy = k.path.contains("DerivedData") && xcode ? "открыт Xcode" : (k.path.hasPrefix(".gradle") && gradle ? "работает Gradle" : nil)
            if k.each {
                for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where isRealFolder(folder + "/" + name) {
                    // "Shop-abcdefghijklmnop": the tail means nothing to a human.
                    let short = k.path.contains("DerivedData") ? name.split(separator: "-").dropLast(name.contains("-") ? 1 : 0).joined(separator: "-") : name
                    items.append(Junk(kind: .folder, id: folder + "/" + name, title: "\(k.title): \(short)", detail: k.detail, bytes: 0, used: modified(folder + "/" + name), busy: busy))
                }
            } else {
                items.append(Junk(kind: .folder, id: folder, title: k.title, detail: k.detail, bytes: 0, used: nil, busy: busy))
            }
        }
        return JunkSection(title: "Кэши инструментов", note: "Скачаются или соберутся снова, когда понадобятся. Первая сборка после этого будет дольше.", items: measured(items))
    }

    // MARK: Projects

    /// A folder that a project can make again, and the file next to it that proves it.
    private static let remade: [String: (proof: String, back: String)] = [
        "node_modules": ("package.json", "npm install"), ".next": ("package.json", "сборка"), "Pods": ("Podfile", "pod install"),
        "target": ("Cargo.toml", "cargo build"), ".build": ("Package.swift", "swift build"),
    ]
    private static let skipped: Set<String> = ["Library", "Applications", "Movies", "Music", "Pictures", "Public", "OrbStack"]

    /// `folders` are working folders of running processes: what they stand in is in use.
    public static func projects(home: String = NSHomeDirectory(), folders: Set<String> = []) -> JunkSection {
        var items: [Junk] = []
        let device = (try? FileManager.default.attributesOfItem(atPath: home)[.systemNumber] as? NSNumber) ?? nil
        func walk(_ folder: String, _ depth: Int) {
            guard depth <= 6, let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return }
            let all = Set(names)
            for name in names {
                let path = folder + "/" + name
                if let r = remade[name], all.contains(r.proof) {
                    guard isRealFolder(path) else { continue }
                    let busy = folders.contains { $0 == folder || $0.hasPrefix(folder + "/") }
                    items.append(Junk(kind: .folder, id: path, title: "\((folder as NSString).lastPathComponent): \(name)", detail: (folder as NSString).abbreviatingWithTildeInPath + ", вернёт " + r.back,
                                      bytes: 0, used: touched(folder, names), busy: busy ? "проект сейчас запущен" : nil))
                    continue
                }
                if name.hasPrefix(".") || remade[name] != nil || (depth == 0 && skipped.contains(name)) || name.contains(".") && name.hasSuffix("app") { continue }
                // Links and other disks are left alone.
                guard isRealFolder(path), let d = (try? FileManager.default.attributesOfItem(atPath: path)[.systemNumber]) as? NSNumber, d == device else { continue }
                walk(path, depth + 1)
            }
        }
        walk(home, 0)
        return JunkSection(title: "Проекты", note: "Библиотеки и сборки внутри проектов. Ваш код не трогается, команда рядом с названием вернёт всё обратно.", items: measured(items))
    }

    /// The freshest change among the project's own files, without what tools make.
    private static func touched(_ folder: String, _ names: [String]) -> Date? {
        names.filter { remade[$0] == nil && $0 != ".DS_Store" }.compactMap { modified(folder + "/" + $0) }.max()
    }

    // MARK: Simulators

    public static func simulators(now: Date = Date()) -> JunkSection {
        let devices = Simctl.run(["list", "devices", "-j"]), runtimes = Simctl.run(["runtime", "list", "-j"])
        let items = (devices.status == 0 ? parseDevices(Data(devices.out.utf8), now: now) : []) + (runtimes.status == 0 ? parseRuntimes(Data(runtimes.out.utf8), booted: devices.status == 0 ? booted(Data(devices.out.utf8)) : nil) : [])
        return JunkSection(title: "Симуляторы iPhone", note: "Данные программ внутри удалённого симулятора пропадут. Систему для симулятора Xcode скачает снова, это несколько гигабайт.", items: items.sorted { $0.bytes > $1.bytes })
    }

    /// Devices nobody has started for a month and those whose system is gone.
    static func parseDevices(_ data: Data, now: Date) -> [Junk] {
        guard let all = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["devices"] as? [String: [[String: Any]]] else { return [] }
        return all.values.joined().compactMap { d in
            guard let id = d["udid"] as? String, UUID(uuidString: id) != nil, d["state"] as? String == "Shutdown" else { return nil }
            let size = (d["dataPathSize"] as? NSNumber)?.int64Value ?? 0
            let used = (d["lastBootedAt"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
            let orphan = d["isAvailable"] as? Bool == false
            guard size >= least, orphan || used.map({ now.timeIntervalSince($0) > old }) ?? true else { return nil }
            return Junk(kind: .simulator, id: id, title: d["name"] as? String ?? "Симулятор", detail: orphan ? "его версии iOS больше нет" : "симулятор и программы в нём", bytes: size, used: used)
        }
    }

    /// Systems whose simulators are open now.
    static func booted(_ data: Data) -> Set<String> {
        let all = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["devices"] as? [String: [[String: Any]]] ?? [:]
        return Set(all.filter { $0.value.contains { $0["state"] as? String != "Shutdown" } }.keys)
    }

    /// `booted` is nil when it is not known what runs: then nothing may be removed.
    static func parseRuntimes(_ data: Data, booted: Set<String>?) -> [Junk] {
        guard let all = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] else { return [] }
        return all.compactMap { id, r in
            guard UUID(uuidString: id) != nil, r["deletable"] as? Bool == true, let size = (r["sizeBytes"] as? NSNumber)?.int64Value else { return nil }
            // "com.apple.CoreSimulator.SimRuntime.iOS-27-0"
            let name = (r["runtimeIdentifier"] as? String)?.split(separator: ".").last?.split(separator: "-").first.map(String.init) ?? "iOS"
            let busy = booted.map { $0.contains(r["runtimeIdentifier"] as? String ?? "") } ?? true
            return Junk(kind: .runtime, id: id, title: "\(name) \(r["version"] as? String ?? "")", detail: "система для симулятора", bytes: size,
                        used: (r["lastUsedAt"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }, busy: busy ? "симулятор сейчас открыт" : nil)
        }
    }

    // MARK: Docker

    public static func docker(_ engine: Docker) -> JunkSection? {
        guard let use = engine.diskUse() else { return nil }
        var items: [Junk] = []
        if use.images >= least { items.append(Junk(kind: .dockerImages, id: "docker.images", title: "Образы без контейнеров", detail: "скачаются снова, а собранные вами придётся собрать заново", bytes: use.images)) }
        if use.cache >= least { items.append(Junk(kind: .dockerCache, id: "docker.cache", title: "Кэш сборки", detail: "следующая сборка образов будет дольше", bytes: use.cache)) }
        return JunkSection(title: "Docker", note: "Контейнеры и тома с данными не трогаются.", items: items)
    }

    // MARK: Removing

    /// Only what this file itself offers: a known cache or a folder its project can make again.
    static func mayRemove(_ path: String, home: String) -> Bool {
        guard path.hasPrefix(home + "/"), !path.contains("/../"), isRealFolder(path) else { return false }
        for k in known {
            let folder = home + "/" + k.path
            if k.each ? (path as NSString).deletingLastPathComponent == folder : path == folder { return true }
        }
        let parent = (path as NSString).deletingLastPathComponent
        guard let r = remade[(path as NSString).lastPathComponent] else { return false }
        return FileManager.default.fileExists(atPath: parent + "/" + r.proof)
    }

    /// Returns what went wrong, nil when it is gone.
    public static func remove(_ j: Junk, toTrash: Bool, engine: Docker?, home: String = NSHomeDirectory()) -> String? {
        switch j.kind {
        case .folder:
            guard mayRemove(j.id, home: home) else { return "папка изменилась или уже удалена" }
            do {
                let url = URL(fileURLWithPath: j.id)
                if toTrash { try FileManager.default.trashItem(at: url, resultingItemURL: nil) } else { try FileManager.default.removeItem(at: url) }
                return nil
            } catch { return error.localizedDescription }
        case .simulator, .runtime:
            guard UUID(uuidString: j.id) != nil else { return "непонятный номер" }
            // It may have been opened since the look.
            guard simulators().items.contains(where: { $0.id == j.id && $0.busy == nil }) else { return "симулятор уже удалён или сейчас открыт" }
            let r = Simctl.run(j.kind == .simulator ? ["delete", j.id] : ["runtime", "delete", j.id], timeout: 180)
            return r.status == 0 ? nil : String(r.err.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        case .dockerImages, .dockerCache:
            guard let engine else { return "Docker не отвечает" }
            return engine.prune(images: j.kind == .dockerImages) ? nil : "Docker не ответил"
        }
    }

    // MARK: Small things

    private static func isRealFolder(_ path: String) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: path)[.type] as? FileAttributeType) == .typeDirectory
    }

    private static func modified(_ path: String) -> Date? { (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date }

    /// `du` in the background class: it runs on the economical cores and gives way to everything else.
    private static func measured(_ items: [Junk]) -> [Junk] {
        var sizes: [String: Int64] = [:]
        for start in stride(from: 0, to: items.count, by: 50) {
            let part = items[start..<min(items.count, start + 50)]
            let text = Shell.run("/usr/sbin/taskpolicy", ["-b", "/usr/bin/du", "-skx"] + part.map(\.id), timeout: 600).out
            for line in text.split(separator: "\n") {
                let f = line.split(separator: "\t", maxSplits: 1)
                if f.count == 2, let kb = Int64(f[0].trimmingCharacters(in: .whitespaces)) { sizes[String(f[1])] = kb * 1024 }
            }
        }
        return items.map { i in
            var i = i
            i.bytes = sizes[i.id] ?? 0
            return i
        }.filter { $0.bytes >= least }.sorted { $0.bytes > $1.bytes }
    }
}
