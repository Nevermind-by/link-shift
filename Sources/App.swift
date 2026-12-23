import AppKit
import Carbon
import CoreServices

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let storage = RuleStorage()
    private let picker = PickerController()
    private lazy var settingsWindow: SettingsWindowController = {
        let controller = SettingsWindowController(storage: storage)
        controller.isDefaultBrowser = { [weak self] in
            guard let self else { return false }
            return self.systemDefaultBrowser() == self.selfBundleID
        }
        controller.onSetDefaultBrowser = { [weak self] in self?.makeDefaultBrowser() }
        return controller
    }()
    private var statusItem: NSStatusItem?
    private var statusMenu: NSMenu?
    private let lastLinkLabel = NSTextField(labelWithString: L10n.text("Последняя ссылка: нет"))
    private lazy var lastLinkItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private weak var mainWindowMenuItem: NSMenuItem?
    private var reopenLastMenuItem: NSMenuItem?
    private var pending: [LinkRequest] = []
    private var lastRequest: LinkRequest?
    private var showingPicker = false
    private var isStatusMenuOpen = false
    private var ready = false
    private var globalHotKey: EventHotKeyRef?
    private var globalHotKeyHandler: EventHandlerRef?

    private var selfBundleID: String { Bundle.main.bundleIdentifier ?? AppIdentity.bundleID }

    // MARK: - Жизненный цикл

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        AppMenu.install()
        rememberSystemBrowser()
        setupStatusItem()
        registerGlobalHotKey()
        ready = true
        storage.log("запуск, правил: \(storage.rules.count), браузер по умолчанию: \(storage.settings.fallbackBrowserBundleID ?? "неизвестен")")
        showNextIfPossible()
        if let screen = ProcessInfo.processInfo.environment["LINK_SHIFT_OPEN_WINDOW"] {
            switch screen {
            case "settings": settingsWindow.showSettings()
            default: settingsWindow.showRules()
            }
        }
    }

    /// Источник ссылки доступен только внутри этого колбэка: currentAppleEvent
    /// после возврата становится nil, поэтому разбор идёт синхронно здесь.
    func application(_ application: NSApplication, open urls: [URL]) {
        let source = SourceDetector.currentSource()
        let sourceText = source?.bundleID ?? "неизвестен"
        for url in urls where ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            guard let host = url.host, !host.isEmpty else { continue }
            storage.log("ссылка \(safeURLLabel(url)) источник=\(sourceText)")
            enqueue(LinkRequest(url: url, host: host, source: source))
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        picker.dismissIfNeeded()
        unregisterGlobalHotKey()
        storage.log("завершение")
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard settingsWindow.hasUnsavedChanges else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = L10n.text("Отменить несохранённые изменения?")
        alert.informativeText = L10n.text("Введённые сайт, путь и выбранные приложения будут потеряны.")
        alert.addButton(withTitle: L10n.text("Завершить без сохранения"))
        alert.addButton(withTitle: L10n.text("Вернуться к правилу"))
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }

    // MARK: - Браузер по умолчанию

    /// Пока Link Shift не назначен обработчиком, системный браузер - не он.
    /// Запоминаем его только при первом запуске: выбранный пользователем
    /// запасной браузер не должен меняться при каждом старте приложения.
    private func rememberSystemBrowser() {
        guard let system = systemDefaultBrowser() else { return }
        if system == selfBundleID { return }
        guard storage.settings.fallbackBrowserBundleID == nil else { return }
        guard storage.seedFallbackBrowser(system) else {
            storage.log("не удалось сохранить браузер по умолчанию: \(storage.lastError ?? "неизвестная ошибка")")
            Toast.show(L10n.text("Не удалось сохранить браузер для ссылок без правил"), detail: storage.lastError)
            return
        }
        storage.log("запомнен браузер по умолчанию: \(system)")
    }

    private func systemDefaultBrowser() -> String? {
        guard let probe = URL(string: "http://example.com"),
              let appURL = NSWorkspace.shared.urlForApplication(toOpen: probe) else { return nil }
        return Bundle(url: appURL)?.bundleIdentifier
    }

    /// В логах оставляем только схему и хост: URL-путь и параметры могут содержать секреты.
    private func safeURLLabel(_ url: URL) -> String {
        "\(url.scheme ?? "url")://\(url.host ?? "без-хоста")"
    }

    // MARK: - Очередь

    private func enqueue(_ request: LinkRequest) {
        if pending.contains(where: { $0.url == request.url }) { return }
        lastRequest = request

        let fallback = storage.settings.fallbackBrowserBundleID == selfBundleID
            ? nil
            : storage.settings.fallbackBrowserBundleID
        let resolution = RuleEngine.resolve(url: request.url,
                                            source: request.source,
                                            rules: storage.rules,
                                            fallbackBrowserBundleID: fallback)
        switch resolution {
        case .destination(let destination, let rule):
            // Молчаливое правило по умолчанию не должно отнимать возможность
            // создать правило вообще. Для незнакомого приложения-источника
            // предлагаем выбрать назначение один раз.
            if rule == nil, destination.kind == .browser,
               shouldAskOnce(for: request) {
                if !storage.markPrompted(sourceBundleID: request.source?.bundleID, appHost: nil) {
                    storage.log("не удалось сохранить факт показа панели: \(storage.lastError ?? "неизвестная ошибка")")
                }
                storage.log("первый раз для \(request.host) от \(request.source?.bundleID ?? "неизвестного источника"), спрашиваю")
                pending.append(request)
                showNextIfPossible()
                return
            }
            let label = rule.map { "правило \($0.logLabel)" } ?? "правило по умолчанию"
            if destination.kind == .browser, destination.bundleID == selfBundleID {
                storage.log("\(label) указывает на сам Link Shift, спрашиваю")
            } else {
                storage.log("\(label) -> \(destination.bundleID)")
                if perform(destination, url: request.url, host: request.host) { return }
            }
        case .prompt:
            break
        }
        pending.append(request)
        showNextIfPossible()
    }

    /// Правило вида «любой сайт из этого приложения»: только оно означает,
    /// что для источника решение принято целиком. Правило для пары сайт+источник
    /// про остальные ссылки из этого приложения ничего не говорит.
    private func hasCatchAllRule(forSource bundleID: String) -> Bool {
        storage.rules.contains { $0.sourceBundleID == bundleID && $0.host == nil && $0.pathPattern == nil }
    }

    /// Спрашиваем один раз, когда из приложения ещё не приходило ссылок и
    /// общего правила для него нет. Приложение-источник может быть неизвестно:
    /// тогда решает запасной браузер и панель не показывается.
    private func shouldAskOnce(for request: LinkRequest) -> Bool {
        if let sourceID = request.source?.bundleID,
           !hasCatchAllRule(forSource: sourceID),
           !storage.settings.promptedSourceBundleIDs.contains(sourceID) {
            return true
        }
        return false
    }

    private func showNextIfPossible() {
        guard ready, !showingPicker, !pending.isEmpty else { return }
        let request = pending.removeFirst()
        let targets = buildTargets(for: request)
        guard !targets.isEmpty else {
            storage.log("не найден ни один браузер для выбора")
            Toast.show(L10n.text("Не нашёл ни одного браузера"))
            return
        }
        showingPicker = true
        picker.present(request: request, targets: targets) { [weak self] choice in
            guard let self else { return }
            self.showingPicker = false
            if let choice {
                self.persist(choice: choice, request: request)
                _ = self.perform(choice.destination, url: request.url, host: request.host)
            } else {
                // Отмена отменяет: ссылка не открывается, фокус уходит обратно
                // в приложение, откуда она пришла (это делает PickerController).
                self.storage.log("отменено пользователем для \(self.safeURLLabel(request.url))")
            }
            self.showNextIfPossible()
        }
    }

    private func buildTargets(for request: LinkRequest) -> [PickerTarget] {
        var targets: [PickerTarget] = []
        for integration in AppIntegrations.installed() {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: integration.bundleID) else { continue }
            targets.append(PickerTarget(title: integration.name,
                                        subtitle: L10n.text("приложение"),
                                        icon: NSWorkspace.shared.icon(forFile: url.path),
                                        destination: .application(integration.bundleID,
                                                                  scheme: integration.urlScheme)))
        }
        for browser in BrowserCatalog.installed() where browser.bundleID != selfBundleID {
            targets.append(PickerTarget(title: browser.name,
                                        subtitle: nil,
                                        icon: BrowserCatalog.icon(forBundleID: browser.bundleID),
                                        destination: .browser(browser.bundleID)))
        }
        return targets
    }

    private func persist(choice: PickerChoice, request: LinkRequest) {
        guard choice.scope != .none else { return }
        let host: String?
        let sourceID: String?
        let sourceName: String?
        switch choice.scope {
        case .none:
            return
        case .site:
            host = request.host
            sourceID = nil
            sourceName = nil
        case .siteAndSource:
            host = request.host
            sourceID = request.source?.bundleID
            sourceName = request.source?.displayName
        case .sourceOnly:
            host = nil
            sourceID = request.source?.bundleID
            sourceName = request.source?.displayName
        }
        guard choice.scope != .siteAndSource && choice.scope != .sourceOnly || sourceID != nil else {
            return
        }
        guard let rule = storage.add(host: host, sourceBundleID: sourceID, sourceName: sourceName,
                                     destination: choice.destination) else {
            Toast.show(L10n.text("Не удалось сохранить правило"), detail: storage.lastError)
            return
        }
        storage.log("запомнено: \(rule.logLabel)")
        Toast.show(L10n.format("Запомнил: %@", describe(rule)),
                   detail: BrowserCatalog.displayName(forBundleID: choice.destination.bundleID))
        settingsWindow.refresh()
    }

    private func describe(_ rule: Rule) -> String {
        let site = (rule.host ?? L10n.text("любой сайт")) + (rule.pathPattern ?? "")
        let source = rule.sourceName ?? rule.sourceBundleID
        if let source {
            return "\(site) из \(source)"
        }
        return site
    }

    @discardableResult
    private func perform(_ destination: Destination, url: URL, host: String) -> Bool {
        let displayHost = host.lowercased().hasPrefix("www.") ? String(host.dropFirst(4)) : host
        lastLinkLabel.stringValue = L10n.format("Последняя ссылка: %@", displayHost)
        lastLinkLabel.textColor = .labelColor
        if destination.kind == .browser {
            guard let browser = BrowserCatalog.browser(forBundleID: destination.bundleID) else {
                storage.log("браузер \(destination.bundleID) не найден")
                return false
            }
            open(url, in: browser.appURL)
            return true
        }
        guard AppIntegrations.isAvailable(destination),
              let target = RuleEngine.deepLink(for: url, destination: destination) else {
            storage.log("приложение \(destination.bundleID) не поддерживается для deep link")
            Toast.show(L10n.text("Приложение не поддерживается для открытия ссылок"))
            return false
        }
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: destination.bundleID) else {
            storage.log("приложение \(destination.bundleID) не найдено")
            return false
        }
        open(target, in: appURL)
        return true
    }

    private func open(_ url: URL, in appURL: URL) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let target = safeURLLabel(url)
        NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: configuration) { [weak self] _, error in
            guard let self else { return }
            let message = error?.localizedDescription
            Task { @MainActor in
                if let message {
                    self.storage.log("не удалось открыть \(target): \(message)")
                    Toast.show(L10n.text("Не удалось открыть ссылку"), detail: message)
                }
            }
        }
    }


    // MARK: - Горячая клавиша

    private func registerGlobalHotKey() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                      eventKind: UInt32(kEventHotKeyPressed))
        let callback: EventHandlerUPP = { _, _, userData in
            guard let userData else { return noErr }
            let delegate = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()
            Task { @MainActor in delegate.globalHotKeyActivated() }
            return noErr
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        let installStatus = InstallEventHandler(GetApplicationEventTarget(), callback, 1,
                                                &eventType, context, &globalHotKeyHandler)
        guard installStatus == noErr else {
            storage.log("не удалось установить обработчик горячей клавиши: \(installStatus)")
            return
        }

        let identifier = EventHotKeyID(signature: OSType(0x4C535748), id: 1)
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_O), UInt32(cmdKey | optionKey), identifier,
                                        GetApplicationEventTarget(), 0, &globalHotKey)
        guard status == noErr else {
            storage.log("горячая клавиша Option-Command-O недоступна: \(status)")
            if let globalHotKeyHandler {
                RemoveEventHandler(globalHotKeyHandler)
                self.globalHotKeyHandler = nil
            }
            Toast.show(L10n.text("Горячая клавиша ⌥⌘O недоступна"), detail: L10n.text("Действие есть в меню Link Shift"))
            return
        }
        storage.log("зарегистрирована горячая клавиша Option-Command-O")
        reopenLastMenuItem?.title = L10n.text("Выбрать приложение")
    }

    private func unregisterGlobalHotKey() {
        if let globalHotKey {
            UnregisterEventHotKey(globalHotKey)
            self.globalHotKey = nil
        }
        if let globalHotKeyHandler {
            RemoveEventHandler(globalHotKeyHandler)
            self.globalHotKeyHandler = nil
        }
    }

    private func globalHotKeyActivated() {
        if !isStatusMenuOpen { openLastDifferently() }
    }

    // MARK: - Меню

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        guard let button = item.button else {
            storage.log("не удалось создать кнопку значка в строке меню")
            return
        }
        // Упрощённый монохромный силуэт фирменных звеньев. Подготовлен в 22×18 pt
        // с @2x ресурсом и является шаблоном, поэтому следует теме строки меню.
        if let image = Bundle.main.image(forResource: NSImage.Name("MenuBarTemplate")) {
            image.isTemplate = true
            image.size = NSSize(width: 22, height: 18)
            button.image = image
        } else {
            button.title = "⇄"
        }
        button.toolTip = "Link Shift"
        button.target = self
        button.action = #selector(statusItemClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        lastLinkLabel.font = .menuFont(ofSize: 0)
        lastLinkLabel.textColor = .secondaryLabelColor
        lastLinkLabel.lineBreakMode = .byTruncatingMiddle
        let lastLinkRow = NSView(frame: NSRect(x: 0, y: 0, width: 250, height: 22))
        lastLinkLabel.frame = NSRect(x: 14, y: 0, width: 236, height: 22)
        lastLinkRow.addSubview(lastLinkLabel)
        lastLinkLabel.setAccessibilityLabel(L10n.text("Последняя ссылка"))
        lastLinkItem.view = lastLinkRow
        lastLinkItem.isEnabled = false
        let menu = NSMenu()
        menu.delegate = self
        let mainWindowItem = menu.addItem(withTitle: L10n.text("Открыть"), action: #selector(toggleMainWindow), keyEquivalent: "")
        mainWindowMenuItem = mainWindowItem
        menu.addItem(.separator())
        menu.addItem(lastLinkItem)
        let reopenItem = menu.addItem(withTitle: L10n.text("Выбрать приложение"),
                                      action: #selector(openLastDifferently), keyEquivalent: "")
        reopenItem.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
        reopenLastMenuItem = reopenItem
        reopenItem.isEnabled = lastRequest != nil
        menu.addItem(.separator())
        let quitItem = menu.addItem(withTitle: L10n.text("Выйти из Link Shift"), action: #selector(quit), keyEquivalent: "")
        quitItem.image = NSImage(systemSymbolName: "power", accessibilityDescription: nil)
        for menuItem in menu.items where menuItem.action != nil {
            menuItem.target = self
        }
        statusMenu = menu
        item.isVisible = true
        statusItem = item
        verifyStatusItemVisible()
    }

    /// Создание NSStatusItem не означает, что пункт реально попал в строку меню:
    /// при запуске из урезанного окружения окно значка не создаётся, приложение
    /// живо, но взаимодействовать с ним нечем. Проверяем по окну кнопки.
    private func verifyStatusItemVisible(attempt: Int = 0) {
        guard let item = statusItem else { return }
        if let window = item.button?.window {
            storage.log("значок Link Shift в строке меню создан, x=\(Int(window.frame.origin.x))")
            return
        }
        guard attempt < 10 else {
            storage.log("значок НЕ появился в строке меню: у кнопки нет окна, интерфейс недоступен")
            return
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 100_000_000)
            self?.verifyStatusItemVisible(attempt: attempt + 1)
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        reopenLastMenuItem?.isEnabled = lastRequest != nil
        if settingsWindow.isMainWindowVisible {
            mainWindowMenuItem?.title = L10n.text("Свернуть")
        } else if settingsWindow.isMainWindowMiniaturized {
            mainWindowMenuItem?.title = L10n.text("Показать")
        } else {
            mainWindowMenuItem?.title = L10n.text("Открыть")
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        if menu === statusMenu { isStatusMenuOpen = true }
    }

    func menuDidClose(_ menu: NSMenu) {
        if menu === statusMenu { isStatusMenuOpen = false }
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            settingsWindow.showRules()
            return
        }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            statusMenu?.popUp(positioning: nil,
                              at: NSPoint(x: 0, y: sender.bounds.height),
                              in: sender)
        } else {
            settingsWindow.showRules()
        }
    }

    @objc private func openLastDifferently() {
        guard let request = lastRequest else {
            Toast.show(L10n.text("Последней ссылки пока нет"))
            return
        }
        pending.append(request)
        showNextIfPossible()
    }

    @objc private func toggleMainWindow() {
        if settingsWindow.isMainWindowVisible {
            settingsWindow.minimizeMainWindow()
        } else {
            settingsWindow.showRules()
        }
    }

    @objc private func revealFolder() {
        NSWorkspace.shared.open(storage.directory)
    }

    @objc private func makeDefaultBrowser() {
        defer { settingsWindow.refresh() }
        if let system = systemDefaultBrowser(), system != selfBundleID,
           storage.settings.fallbackBrowserBundleID == nil {
            guard storage.seedFallbackBrowser(system) else {
                Toast.show(L10n.text("Не удалось сохранить браузер для ссылок без правил"), detail: storage.lastError)
                return
            }
            storage.log("перед назначением запомнен браузер: \(system)")
        } else if storage.settings.fallbackBrowserBundleID == nil {
            Toast.show(L10n.text("Сначала выберите браузер для ссылок без правил"))
            return
        }
        let status = LSSetDefaultHandlerForURLScheme("http" as CFString, selfBundleID as CFString)
        let statusSecure = LSSetDefaultHandlerForURLScheme("https" as CFString, selfBundleID as CFString)
        storage.log("назначение браузером по умолчанию: http=\(status) https=\(statusSecure)")
        if status != 0 || statusSecure != 0 {
            Toast.show(L10n.text("Не удалось назначить автоматически"),
                       detail: L10n.text("Системные настройки → Рабочий стол и Dock → Веб-браузер по умолчанию"))
        } else {
            Toast.show(L10n.text("Link Shift назначен браузером по умолчанию"))
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

@main
struct LinkShiftMain {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        // LaunchServices may pass a legacy -psn_* argument when opening the app.
        // Enter CLI mode only for explicit long options so normal GUI launches remain intact.
        if arguments.first?.hasPrefix("--") == true || arguments.first == "-h" {
            exit(LinkShiftCLI.run(arguments))
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
