import Foundation

/// Says in a few plain words what a process is. Unknown ones get an honest general answer.
public enum Explain {
    private static let words: [String: String] = [
        // The core of macOS
        "kernel_task": "ядро macOS, заодно остужает процессор", "launchd": "запускает все остальные процессы", "WindowServer": "рисует всё, что на экране",
        "loginwindow": "вход в систему и сеанс", "logd": "системный журнал", "diagnosticd": "системный журнал, передаёт записи программам", "syslogd": "системный журнал",
        "powerd": "сон и питание", "thermalmonitord": "следит за нагревом", "notifyd": "сигналы между программами", "distnoted": "сигналы между программами",
        "cfprefsd": "хранит настройки программ", "runningboardd": "решает, каким программам сколько работать", "launchservicesd": "список открытых программ",
        "lsd": "какой программой что открывать", "configd": "настройки сети", "opendirectoryd": "учётные записи и пароли", "securityd": "ключи и сертификаты",
        "trustd": "проверяет сертификаты сайтов", "tccd": "разрешения: камера, микрофон, файлы", "syspolicyd": "проверяет программы перед запуском",
        "amfid": "проверяет подписи программ", "XprotectService": "встроенный антивирус", "XProtect": "встроенный антивирус", "endpointsecurityd": "защита системы",
        "sandboxd": "ограничивает программы", "coreservicesd": "общие службы macOS", "fseventsd": "следит за изменением файлов", "diskarbitrationd": "подключает диски",
        "revisiond": "версии документов", "coreduetd": "изучает привычки, чтобы экономить энергию", "dasd": "выбирает время для фоновых задач", "UserEventAgent": "реагирует на события системы",
        "contextstored": "следит за состоянием Mac для фоновых задач", "watchdogd": "перезагрузит Mac, если тот зависнет", "sysmond": "отдаёт цифры «Мониторингу системы»",
        "symptomsd": "ищет неполадки сети", "spindump": "записывает, почему программа зависла", "ReportCrash": "записывает сбои программ", "analyticsd": "статистика для Apple",
        "osanalyticshelper": "отчёты о сбоях", "tailspind": "записывает причины подтормаживаний", "ps": "список процессов", "top": "список процессов",
        "kextd": "загружает драйверы", "kernelmanagerd": "загружает драйверы", "nsurlsessiond": "фоновые загрузки программ", "nsurlstoraged": "кэш загрузок",
        "containermanagerd": "папки программ", "secinitd": "готовит защищённый запуск программ", "ctkd": "ключи доступа", "biometrickitd": "Touch ID", "coreauthd": "Touch ID и пароль",
        // Search, photos, intelligence
        "mds": "поиск Spotlight", "mds_stores": "поиск Spotlight, записывает файлы в базу", "mdworker": "поиск Spotlight, читает файлы", "mdworker_shared": "поиск Spotlight, читает файлы",
        "mdbulkimport": "поиск Spotlight", "mdwrite": "поиск Spotlight", "corespotlightd": "поиск Spotlight внутри программ", "Spotlight": "окно поиска", "spotlightknowledged": "умный поиск Spotlight",
        "suggestd": "подсказки Siri", "photoanalysisd": "«Фото» узнаёт лица и предметы", "photolibraryd": "медиатека «Фото»", "mediaanalysisd": "разбирает фото и видео",
        "knowledge-agent": "привычки для подсказок Siri", "assistantd": "Siri", "siriactionsd": "быстрые команды", "Siri": "Siri", "duetexpertd": "подсказки Siri",
        "intelligenceplatformd": "Apple Intelligence", "modelmanagerd": "модели Apple Intelligence", "ModelCatalogAgent": "модели Apple Intelligence", "BiomeAgent": "привычки для подсказок Siri", "biomed": "привычки для подсказок Siri",
        // Cloud, updates, copies
        "bird": "файлы iCloud Drive", "cloudd": "обмен с iCloud", "cloudphotod": "«Фото» в iCloud", "fileproviderd": "облачные папки", "apsd": "push-уведомления", "akd": "вход в Apple ID",
        "accountsd": "учётные записи", "identityservicesd": "iMessage и FaceTime", "imagent": "iMessage", "callservicesd": "звонки", "sharingd": "AirDrop и Handoff", "rapportd": "связь с вашими устройствами",
        "backupd": "копия Time Machine", "backupd-helper": "расписание Time Machine", "softwareupdated": "обновления macOS", "mobileassetd": "скачивает части macOS", "appstoreagent": "App Store",
        "appstored": "App Store", "installd": "установка программ", "system_installd": "установка обновлений", "STExtractionService": "распаковывает устанавливаемую программу", "storagekitd": "работа с дисками",
        "storedownloadd": "загрузки App Store", "remindd": "«Напоминания»", "calaccessd": "«Календарь»", "CalendarAgent": "«Календарь»", "contactsd": "«Контакты»", "AddressBookSourceSync": "«Контакты»",
        // Sound, network, devices
        "coreaudiod": "звук", "audiomxd": "звук и плееры", "mediaremoted": "управление музыкой", "bluetoothd": "Bluetooth", "airportd": "Wi-Fi", "wifid": "Wi-Fi", "WiFiAgent": "Wi-Fi", "mDNSResponder": "адреса сайтов и устройств",
        "locationd": "геопозиция", "timed": "точное время", "usbd": "USB", "cameracaptured": "камера", "VDCAssistant": "камера", "appleh16camerad": "камера", "corebrightnessd": "яркость экрана",
        "displaypolicyd": "мониторы", "colorsync.displayservices": "цвета экрана", "AirPlayXPCHelper": "AirPlay", "netbiosd": "общие папки", "smbd": "общие папки", "sshd": "вход на Mac по сети", "screensharingd": "общий экран",
        "replayd": "запись экрана", "screencaptureui": "снимок экрана", "screencapture": "снимок экрана", "nettop": "сеть по программам, его запускает Hogwatch",
        // Desk
        "Finder": "файлы и рабочий стол", "Dock": "Dock и рабочие столы", "SystemUIServer": "строка меню", "ControlCenter": "Пункт управления и часы", "Control Center": "Пункт управления и часы", "NotificationCenter": "уведомления и виджеты",
        "Notification Center": "уведомления и виджеты", "usernoted": "уведомления", "chronod": "обновляет виджеты", "WallpaperAgent": "обои", "TextInputMenuAgent": "переключатель языка", "imklaunchagent": "ввод текста", "universalaccessd": "универсальный доступ",
        "pboard": "буфер обмена", "iconservicesagent": "значки файлов", "iconservicesd": "значки файлов", "QuickLookUIService": "быстрый просмотр", "quicklookd": "быстрый просмотр", "talagent": "сохраняет окна программ", "ViewBridgeAuxiliary": "окна из других программ",
        // Phone simulator
        "SpringBoard": "экран «Домой» в симуляторе iPhone", "launchd_sim": "запускает симулятор iPhone", "backboardd": "экран и касания в симуляторе iPhone", "com.apple.CoreSimulator.CoreSimulatorService": "управляет симуляторами iPhone",
        // Work
        "node": "программа на JavaScript", "bun": "программа на JavaScript", "deno": "программа на JavaScript", "python": "программа на Python", "ruby": "программа на Ruby", "java": "программа на Java", "php": "программа на PHP",
        "go": "сборка на Go", "cargo": "сборка на Rust", "rustc": "компилятор Rust", "clang": "компилятор C", "swift-frontend": "компилятор Swift", "swiftc": "компилятор Swift", "swift-build": "сборка на Swift", "ld": "собирает программу из частей",
        "xcodebuild": "сборка Xcode", "SWBBuildService": "сборка Xcode", "XCBBuildService": "сборка Xcode", "SourceKitService": "подсказки кода в Xcode", "sourcekit-lsp": "подсказки кода Swift", "lldb-rpc-server": "отладчик Xcode", "esbuild": "сборка сайта", "git": "история кода",
        "adb": "связь с Android", "qemu-system-aarch64": "эмулятор Android", "watchman": "следит за файлами проекта", "postgres": "база данных", "redis-server": "база данных в памяти", "mysqld": "база данных", "mongod": "база данных", "nginx": "веб-сервер", "caddy": "веб-сервер",
        "ollama": "нейросети на вашем Mac", "ffmpeg": "обработка видео и звука", "zsh": "командная строка", "bash": "командная строка", "sh": "командная строка", "fish": "командная строка", "tmux": "окна терминала", "login": "вход в терминал", "ssh": "связь с сервером",
        "caffeinate": "не даёт Mac уснуть", "com.apple.Virtualization.VirtualMachine": "виртуальная машина", "claude": "помощник Claude Code", "codex": "помощник Codex", "gemini": "помощник Gemini", "yes": "проверка нагрузки",
        // Programs
        "Hogwatch": "это я", "Safari": "браузер", "Firefox": "браузер", "Google Chrome": "браузер", "Arc": "браузер", "Brave Browser": "браузер", "Microsoft Edge": "браузер", "Yandex": "браузер", "Opera": "браузер",
        "Claude": "помощник Claude", "ChatGPT": "помощник ChatGPT", "Cursor": "редактор кода", "Visual Studio Code": "редактор кода", "Code": "редактор кода", "Xcode": "разработка для Apple", "Android Studio": "разработка для Android",
        "OrbStack": "контейнеры и Linux", "Docker": "контейнеры", "Terminal": "командная строка", "iTerm": "командная строка", "Warp": "командная строка", "Telegram": "мессенджер", "WhatsApp": "мессенджер", "Slack": "рабочий чат", "Discord": "голосовой чат", "zoom.us": "видеозвонки",
        "DaVinci Resolve": "монтаж видео", "Figma": "дизайн", "Notion": "заметки", "Obsidian": "заметки", "Spotify": "музыка", "Music": "музыка", "Raycast": "быстрый запуск", "Activity Monitor": "системный монитор", Grouping.simulator: "iPhone или iPad на экране Mac и всё, что в нём",
    ]

    private static let scripts: [(String, String)] = [
        ("claude", "помощник Claude Code"), ("codex", "помощник Codex"), ("gemini", "помощник Gemini"), ("expo", "сервер разработки Expo"), ("metro", "собирает код React Native"), ("vite", "сервер разработки сайта"),
        ("next", "сервер разработки Next.js"), ("webpack", "сборка сайта"), ("tsserver", "подсказки кода TypeScript"), ("typescript", "подсказки кода TypeScript"), ("eslint", "проверка кода"), ("mcp", "инструмент для ИИ-помощника"),
        ("npm", "запускает команду проекта"), ("pnpm", "запускает команду проекта"), ("yarn", "запускает команду проекта"), ("gradle", "сборка Android"), ("kotlin", "компилятор Kotlin"), ("http.server", "простой веб-сервер"), ("uvicorn", "веб-сервер на Python"),
        ("n8n", "автоматизация n8n"), ("jupyter", "блокноты Python"), ("manage.py", "сайт на Django"),
    ]

    private static let categories: [String: String] = [
        "developer-tools": "инструмент разработчика", "productivity": "программа для работы", "utilities": "утилита", "graphics-design": "графика и дизайн", "photography": "фото", "video": "видео", "music": "музыка",
        "social-networking": "общение", "business": "программа для работы", "entertainment": "развлечения", "education": "обучение", "finance": "финансы", "news": "новости", "travel": "путешествия", "weather": "погода",
        "healthcare-fitness": "здоровье", "medical": "медицина", "lifestyle": "образ жизни", "reference": "справочник", "sports": "спорт",
    ]

    /// By name alone; nil when the name says nothing. Enough for the history, where only names are kept.
    public static func about(_ name: String) -> String? {
        if let w = words[name] { return w }
        if let colon = name.range(of: ": ") {
            // "node: vite" is an interpreter and its script.
            let script = name[colon.upperBound...].lowercased(), program = name[..<colon.lowerBound].lowercased()
            if let s = scripts.first(where: { script.contains($0.0) }) { return s.1 }
            return words[program] ?? (program.hasPrefix("python") ? words["python"] : nil)
        }
        if name.lowercased().hasPrefix("python") { return words["python"] }
        // Parts of browsers and of programs built on them.
        if name.contains("Helper") || name.contains("Web Content") || name == "plugin-container" {
            if name.contains("GPU") { return "рисует окна программы" }
            if name.contains("Renderer") || name.contains("Web Content") || name == "plugin-container" { return "вкладка или окно" }
            if name.contains("Plugin") { return "расширения программы" }
            return "помощник программы"
        }
        if name.hasPrefix("com.apple.WebKit.") {
            return name.hasSuffix("WebContent") ? "вкладка Safari или страница внутри программы" : (name.hasSuffix("GPU") ? "рисует страницы Safari" : "сеть Safari")
        }
        return nil
    }

    public static func about(_ row: Row) -> String {
        if let w = about(row.name) { return w }
        if row.isGroup, let app = row.main.appPath {
            let info = NSDictionary(contentsOfFile: app + "/Contents/Info.plist")
            if let c = info?["LSApplicationCategoryType"] as? String, let w = c.split(separator: ".").last.flatMap({ categories[String($0)] }) { return w }
            if app.hasPrefix("/System/Library/") { return "часть macOS" }
            return app.hasPrefix("/System/") ? "программа Apple" : "программа"
        }
        return general(row.main)
    }

    /// A process inside a program.
    public static func about(_ p: ProcInfo) -> String { about(p.name) ?? general(p) }

    private static func general(_ p: ProcInfo) -> String {
        if p.path.contains("/Cellar/") || p.path.hasPrefix("/opt/homebrew/") || p.path.hasPrefix("/usr/local/") { return "установлено через Homebrew или вручную" }
        if let app = p.appPath { return "часть программы \(Grouping.appName(app))" }
        if ["/System/", "/usr/libexec/", "/usr/sbin/", "/Library/Apple/"].contains(where: { p.path.hasPrefix($0) }) { return "служба macOS" }
        if p.path.hasPrefix("/usr/bin/") || p.path.hasPrefix("/bin/") { return "команда macOS" }
        if p.path.hasPrefix("/Library/") { return "фоновая служба установленной программы" }
        return p.path.isEmpty ? "неизвестно" : "программа без окна"
    }
}
