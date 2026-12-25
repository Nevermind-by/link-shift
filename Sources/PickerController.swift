import AppKit

struct LinkRequest {
    let url: URL
    let host: String
    let source: SourceApp?
}

enum RememberScope: Int {
    case none = 0
    case site = 1
    case siteAndSource = 2
    case sourceOnly = 3
}

struct PickerTarget {
    let title: String
    let subtitle: String?
    let icon: NSImage?
    let destination: Destination
}

extension PickerTarget {
    /// Поиск по названию, подписи и Bundle ID: люди ищут и «Google Chrome», и `com.google.Chrome`.
    func searchMatches(_ rawQuery: String) -> Bool {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return true }
        for value in [title, subtitle, destination.bundleID] {
            if let value, value.localizedCaseInsensitiveContains(query) { return true }
        }
        return false
    }
}

struct PickerChoice {
    let destination: Destination
    let scope: RememberScope
}

/// Плитка выбора: иконка, название, номер для клавиатуры.
@MainActor
final class TargetTile: NSView {
    private let numberLabel = NSTextField(labelWithString: "")
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let iconView = NSImageView()
    private let onSelect: () -> Void
    private var tracking: NSTrackingArea?
    private var isHovered = false {
        didSet { updateBackground() }
    }

    init(target: PickerTarget, index: Int, onSelect: @escaping () -> Void) {
        self.onSelect = onSelect
        super.init(frame: NSRect(x: 0, y: 0, width: 230, height: 46))
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous

        iconView.image = target.icon
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.stringValue = target.title
        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        subtitleLabel.stringValue = target.subtitle ?? ""
        subtitleLabel.font = .systemFont(ofSize: 10)
        subtitleLabel.textColor = .tertiaryLabelColor
        subtitleLabel.isHidden = target.subtitle == nil
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        numberLabel.stringValue = "\(index + 1)"
        numberLabel.font = .monospacedSystemFont(ofSize: 11, weight: .semibold)
        numberLabel.textColor = .secondaryLabelColor
        numberLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(iconView)
        addSubview(titleLabel)
        addSubview(subtitleLabel)
        addSubview(numberLabel)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 24),
            iconView.heightAnchor.constraint(equalToConstant: 24),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: target.subtitle == nil ? 14 : 8),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: numberLabel.leadingAnchor, constant: -6),

            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 1),
            subtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: numberLabel.leadingAnchor, constant: -6),

            numberLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            numberLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        updateBackground()

        // Плитка - кастомный вид, поэтому подписи для VoiceOver задаются вручную.
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        let label = [target.title, target.subtitle].compactMap { $0 }.joined(separator: ", ")
        setAccessibilityLabel(label)
        setAccessibilityHelp(L10n.text("Открыть ссылку в этом приложении"))
    }

    /// NSView не обрабатывает нажатие кастомной кнопки сам: без этого VoiceOver-активация
    /// (VO+Space) на плитке ничего не делает. onSelect вызывает PickerController.choose.
    override func accessibilityPerformPress() -> Bool {
        onSelect()
        return true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: 230, height: 46) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .activeInKeyWindow],
                                  owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func mouseDown(with event: NSEvent) { onSelect() }

    private func updateBackground() {
        layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isHovered ? 0.10 : 0.05).cgColor
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBackground()
    }
}

/// Безрамочная панель: нужен свой ответ на canBecomeKey, иначе клавиатура не работает.
final class PickerPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class PickerController: NSObject, NSWindowDelegate, NSSearchFieldDelegate {
    private var panel: PickerPanel?
    private var allTargets: [PickerTarget] = []
    private var targets: [PickerTarget] = []
    private var searchField: NSSearchField?
    private var gridView: NSGridView?
    private var stackView: NSStackView?
    private var emptyLabel: NSTextField?
    private var completion: ((PickerChoice?) -> Void)?
    private var rememberCheckbox: NSButton?
    private var scopePopup: NSPopUpButton?
    private var keyMonitor: Any?
    private var previousApp: NSRunningApplication?
    private var resolved = false
    private var pendingNumber = ""
    private var digitTask: Task<Void, Never>?

    func present(request: LinkRequest,
                 targets: [PickerTarget],
                 completion: @escaping (PickerChoice?) -> Void) {
        if panel != nil { finish(nil) }
        self.allTargets = targets
        self.targets = targets
        self.completion = completion
        self.resolved = false
        pendingNumber = ""
        digitTask?.cancel()
        digitTask = nil

        let panel = PickerPanel(contentRect: NSRect(x: 0, y: 0, width: 540, height: 320),
                                styleMask: [.borderless],
                                backing: .buffered,
                                defer: false)
        panel.isMovableByWindowBackground = true
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.hasShadow = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.delegate = self
        panel.isReleasedWhenClosed = false

        let content = NSView()
        content.wantsLayer = true
        content.layer?.cornerRadius = 18
        content.layer?.cornerCurve = .continuous
        content.layer?.masksToBounds = true
        panel.contentView = content
        if let glass = Self.makeGlassBackground() {
            glass.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(glass)
            NSLayoutConstraint.activate([
                glass.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                glass.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                glass.topAnchor.constraint(equalTo: content.topAnchor),
                glass.bottomAnchor.constraint(equalTo: content.bottomAnchor)
            ])
        }

        let hostLabel = NSTextField(labelWithString: request.host)
        hostLabel.font = .systemFont(ofSize: 19, weight: .semibold)
        hostLabel.lineBreakMode = .byTruncatingMiddle

        let sourceText = (request.source?.isKnown == true)
            ? L10n.format("Ссылка из %@", request.source?.displayName ?? L10n.text("приложения"))
            : L10n.text("Источник не определён")
        let sourceLabel = NSTextField(labelWithString: sourceText)
        sourceLabel.font = .systemFont(ofSize: 11)
        sourceLabel.textColor = .secondaryLabelColor

        let grid = NSGridView()
        grid.rowSpacing = 8
        grid.columnSpacing = 8
        self.gridView = grid

        // Поиск нужен, когда браузеров и приложений много: список плиток
        // перестаёт читаться глазами. Фильтр идёт по названию, подписи и Bundle ID.
        let search = NSSearchField()
        search.placeholderString = L10n.text("Поиск по названию или Bundle ID")
        search.setAccessibilityLabel(L10n.text("Поиск по названию или Bundle ID"))
        search.delegate = self
        search.target = self
        search.action = #selector(commitSearch)
        search.translatesAutoresizingMaskIntoConstraints = false
        self.searchField = search

        let empty = NSTextField(labelWithString: L10n.text("Ничего не найдено"))
        empty.font = .systemFont(ofSize: 12)
        empty.textColor = .secondaryLabelColor
        empty.isHidden = true
        self.emptyLabel = empty

        let checkbox = NSButton(checkboxWithTitle: L10n.text("Запомнить"), target: self, action: #selector(toggleRemember))
        checkbox.state = .off
        checkbox.font = .systemFont(ofSize: 12)
        self.rememberCheckbox = checkbox

        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.addItem(withTitle: L10n.text("для этого сайта"))
        popup.addItem(withTitle: L10n.text("для этого сайта из этого приложения"))
        popup.addItem(withTitle: L10n.text("для всех ссылок из этого приложения"))
        if request.source?.isKnown != true {
            popup.item(at: 1)?.isEnabled = false
            popup.item(at: 2)?.isEnabled = false
        }
        popup.isEnabled = false
        popup.font = .systemFont(ofSize: 12)
        self.scopePopup = popup

        let rememberRow = NSStackView(views: [checkbox, popup])
        rememberRow.orientation = .horizontal
        rememberRow.spacing = 8
        rememberRow.alignment = .centerY

        let closeButton = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: L10n.text("Закрыть"))!,
                                   target: self, action: #selector(cancel))
        closeButton.isBordered = false
        closeButton.contentTintColor = .tertiaryLabelColor
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(closeButton)

        let hint = NSTextField(labelWithString: L10n.text("Цифра или Enter · Esc отмена"))
        hint.font = .systemFont(ofSize: 10)
        hint.textColor = .tertiaryLabelColor

        let stack = NSStackView(views: [hostLabel, sourceLabel, search, grid, empty, rememberRow, hint])
        self.stackView = stack
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        populateGrid()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 22),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -16),
            closeButton.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            closeButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            search.widthAnchor.constraint(equalToConstant: 500)
        ])

        let height = Self.height(forRows: Self.rowCount(for: targets.count))
        if let forced = ProcessInfo.processInfo.environment["LINK_SWITCH_APPEARANCE"] {
            panel.appearance = NSAppearance(named: forced == "light" ? .aqua : .darkAqua)
        }
        previousApp = NSWorkspace.shared.frontmostApplication
        let screen = Self.activeScreen()
        panel.setContentSize(NSSize(width: 540, height: max(260, height)))
        let center = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let target = NSRect(x: center.midX - 270,
                            y: center.midY - panel.frame.height / 2,
                            width: 540,
                            height: panel.frame.height)
        panel.setFrame(target.offsetBy(dx: 0, dy: -10), display: false)
        panel.alphaValue = 0
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(search)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(target, display: true)
            panel.animator().alphaValue = 1
        }
        self.panel = panel

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel == event.window else { return event }
            return self.handleKey(event) ? nil : event
        }
    }

    /// Экран, на котором сейчас курсор: панель должна появляться там, где человек работает.
    static func activeScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
    }

    // Стеклянный фон: NSVisualEffectView доступен на всех поддерживаемых версиях.
    private static func makeGlassBackground() -> NSView? {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        if event.keyCode == 53 { // Esc
            finish(nil)
            return true
        }
        if event.keyCode == 36 || event.keyCode == 76 { // Return / Enter
            if !targets.isEmpty { choose(index: 0) }
            return true
        }
        // Пока в поиске есть запрос, цифры принадлежат строке запроса.
        // В пустом поле цифра - ускоритель плитки: панель открывается с фокусом в поиске,
        // и без этого подсказка «Цифра или Enter» не работала бы в исходном состоянии.
        if panel?.firstResponder is NSTextView, !(searchField?.stringValue.isEmpty ?? true) { return false }
        guard let chars = event.charactersIgnoringModifiers,
              chars.count == 1,
              let digit = Int(chars), digit >= 0, digit <= 9 else {
            return false
        }
        var candidate = pendingNumber + String(digit)
        let numbers = targets.indices.map { String($0 + 1) }
        if !numbers.contains(where: { $0.hasPrefix(candidate) }) {
            digitTask?.cancel()
            pendingNumber = ""
            candidate = String(digit)
            guard numbers.contains(where: { $0.hasPrefix(candidate) }) else { return true }
        }
        pendingNumber = candidate
        digitTask?.cancel()
        if let index = numbers.firstIndex(of: candidate),
           !numbers.contains(where: { $0.count > candidate.count && $0.hasPrefix(candidate) }) {
            pendingNumber = ""
            choose(index: index)
        } else {
            digitTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 550_000_000)
                guard let self, !Task.isCancelled else { return }
                let typed = self.pendingNumber
                self.pendingNumber = ""
                self.digitTask = nil
                if let index = self.targets.indices.first(where: { String($0 + 1) == typed }) {
                    self.choose(index: index)
                }
            }
        }
        return true
    }

    // MARK: - Поиск

    func controlTextDidChange(_ notification: Notification) {
        applyFilter()
    }

    @objc private func commitSearch() {
        if !targets.isEmpty { choose(index: 0) }
    }

    private func applyFilter() {
        let query = searchField?.stringValue ?? ""
        targets = allTargets.filter { $0.searchMatches(query) }
        pendingNumber = ""
        digitTask?.cancel()
        digitTask = nil
        populateGrid()
        updatePanelHeight()
    }

    /// Плитки нумеруются по видимому списку, поэтому номер всегда совпадает с тем,
    /// что человек видит на экране, а не с позицией в полном перечне.
    ///
    /// Сетка пересоздаётся целиком: NSGridView.removeRow оставляет старые плитки
    /// подвидми и они рисуются поверх новой раскладки.
    private func populateGrid() {
        guard let stack = stackView, let old = gridView else { return }
        let grid = makeGrid()
        grid.isHidden = targets.isEmpty
        if let index = stack.arrangedSubviews.firstIndex(of: old) {
            stack.removeArrangedSubview(old)
            old.removeFromSuperview()
            stack.insertArrangedSubview(grid, at: index)
        } else {
            stack.addArrangedSubview(grid)
        }
        gridView = grid
        emptyLabel?.isHidden = !targets.isEmpty
    }

    private func makeGrid() -> NSGridView {
        let grid = NSGridView()
        grid.rowSpacing = 8
        grid.columnSpacing = 8
        for chunkStart in stride(from: 0, to: targets.count, by: 2) {
            var row: [NSView] = []
            for offset in 0..<2 {
                let i = chunkStart + offset
                if i < targets.count {
                    let tile = TargetTile(target: targets[i], index: i) { [weak self] in
                        self?.choose(index: i)
                    }
                    row.append(tile)
                } else {
                    row.append(NSGridCell.emptyContentView)
                }
            }
            grid.addRow(with: row)
        }
        return grid
    }

    private func updatePanelHeight() {
        guard let panel else { return }
        var frame = panel.frame
        let top = frame.maxY
        frame.size.height = Self.height(forRows: Self.rowCount(for: targets.count))
        frame.origin.y = top - frame.size.height
        panel.setFrame(frame, display: true)
    }

    static func rowCount(for targets: Int) -> Int {
        max(1, Int(ceil(Double(targets) / 2)))
    }

    static func height(forRows rows: Int) -> CGFloat {
        max(260, 186 + CGFloat(rows) * 54)
    }

    @objc private func cancel() { finish(nil) }

    @objc private func toggleRemember() {
        scopePopup?.isEnabled = rememberCheckbox?.state == .on
    }

    private func choose(index: Int) {
        digitTask?.cancel()
        digitTask = nil
        pendingNumber = ""
        guard targets.indices.contains(index) else { return }
        var scope: RememberScope = .none
        if rememberCheckbox?.state == .on {
            let selected = scopePopup?.indexOfSelectedItem ?? 0
            scope = RememberScope(rawValue: selected + 1) ?? .site
        }
        finish(PickerChoice(destination: targets[index].destination, scope: scope))
    }

    func dismissIfNeeded() {
        if panel != nil { finish(nil) }
    }

    private func finish(_ choice: PickerChoice?) {
        guard !resolved else { return }
        resolved = true
        digitTask?.cancel()
        digitTask = nil
        pendingNumber = ""
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        let callback = completion
        completion = nil
        let window = panel
        panel = nil
        window?.orderOut(nil)
        window?.delegate = nil
        // При выборе фокус заберёт браузер или приложение. При отмене возвращаем
        // его тому, откуда пришла ссылка, чтобы не оставлять пустое приложение в фокусе.
        if choice == nil, let previous = previousApp, previous.bundleIdentifier != Bundle.main.bundleIdentifier {
            previous.activate()
        }
        previousApp = nil
        callback?(choice)
    }

    func windowWillClose(_ notification: Notification) {
        if !resolved { finish(nil) }
    }
}
