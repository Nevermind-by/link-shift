import AppKit
import ServiceManagement

/// Переключатель разделов в стиле макета: пилюля с двумя сегментами.
private final class PageSwitcher: NSView {
    var onSelect: ((Int) -> Void)?
    private var segments: [SegmentButton] = []

    private final class SegmentButton: NSButton {
        var isActive = false {
            didSet { needsDisplay = true }
        }

        override var wantsUpdateLayer: Bool { true }

        override func updateLayer() {
            let shape = CALayer()
            shape.cornerRadius = 7
            shape.frame = bounds
            shape.backgroundColor = isActive ? NSColor.controlAccentColor.cgColor : NSColor.clear.cgColor
            layer?.backgroundColor = shape.backgroundColor
            layer?.cornerRadius = 7
            contentTintColor = isActive ? .white : .labelColor
        }
    }

    init(titles: [String]) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.backgroundColor = RulePalette.selection.cgColor

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -3),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
            heightAnchor.constraint(equalToConstant: 36)
        ])

        for (index, title) in titles.enumerated() {
            let button = SegmentButton(title: title, target: self, action: #selector(tapped(_:)))
            button.tag = index
            button.isBordered = false
            button.bezelStyle = .inline
            button.setButtonType(.momentaryPushIn)
            button.font = .systemFont(ofSize: 14, weight: .regular)
            button.alignment = .center
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 92).isActive = true
            button.heightAnchor.constraint(equalToConstant: 30).isActive = true
            button.setAccessibilityRole(.radioButton)
            button.setAccessibilityLabel(title)
            segments.append(button)
            stack.addArrangedSubview(button)
        }
        select(0)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.cornerRadius = 9
        layer?.backgroundColor = RulePalette.selection.cgColor
    }

    func select(_ index: Int) {
        for (position, segment) in segments.enumerated() {
            segment.isActive = position == index
            segment.font = .systemFont(ofSize: 14, weight: position == index ? .medium : .regular)
            segment.state = position == index ? .on : .off
        }
    }

    @objc private func tapped(_ sender: NSButton) {
        select(sender.tag)
        onSelect?(sender.tag)
    }
}

/// Окно настроек: правила списком, поведение по умолчанию, импорт-экспорт.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate, NSSearchFieldDelegate {
    private let storage: RuleStorage
    private lazy var routeChecker = RouteCheckWindowController(storage: storage)
    private lazy var quickAdd = QuickAddWindowController()
    private var window: NSWindow?
    private var pageSwitcher: PageSwitcher?
    private var rulesPage: NSView?
    private var settingsPage: NSView?
    private var listView: RuleListView?
    private var search: NSSearchField?
    private var sourceFilter: NSPopUpButton?
    private var moreButton: NSButton?
    private var countLabel: NSTextField?
    private var sort: RuleListSort = .site
    private var sortAscending = true

    private var launchAtLoginButton: NSButton?
    private var defaultBrowserTitle: NSTextField?
    private var defaultBrowserDetail: NSTextField?
    private var defaultBrowserBadge: NSView?
    private var defaultBrowserButton: NSButton?
    private var unmatchedBehaviorPopup: NSPopUpButton?
    private var fallbackRow: NSView?
    private var fallbackRowSeparator: NSView?
    private var fallbackPopup: NSPopUpButton?

    /// Отмена удаления правил: окно берёт менеджер у делегата.
    private let rulesUndoManager = UndoManager()
    private var editorView: NSView?
    private var editorSiteField: NSTextField?
    private var editorPathField: NSTextField?
    private var editorSourceChooser: SearchChooser?
    private var editorTargetChooser: SearchChooser?
    private var editorErrorLabel: NSTextField?
    private var editorSaveButton: NSButton?
    private var editorTouched = false
    private var editingRule: Rule?
    private var editorGroupKey: String?
    private var sourceOptions: [(name: String, bundleID: String)] = []
    private var targetOptions: [Destination] = []
    private var targetTitles: [String] = []

    /// Фактическая высота обычного контрола: AppKit поднимает кнопку с безелем до своего минимума,
    /// поэтому константу не задаём, а спрашиваем у кнопки один раз.
    private lazy var controlHeight: CGFloat = {
        let sample = NSButton(title: "Сохранить", target: nil, action: nil)
        sample.bezelStyle = .rounded
        sample.setButtonType(.momentaryPushIn)
        return max(32, sample.fittingSize.height)
    }()

    private var hasShownRulesLoadWarning = false
    var isDefaultBrowser: (() -> Bool)?
    /// Имя фактического обработчика http и https, когда это не Link Shift.
    var systemBrowserName: (() -> String?)?
    var onSetDefaultBrowser: (() -> Void)?

    init(storage: RuleStorage) {
        self.storage = storage
        super.init()
    }

    // MARK: - Окно

    func show() {
        if window == nil { build() }
        updateActivationPolicy()
        refresh()
        if !hasShownRulesLoadWarning, let error = storage.rulesLoadError {
            hasShownRulesLoadWarning = true
            presentError(error)
        }
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func showRules() {
        if window == nil { build() }
        selectPage(0)
        show()
    }

    func showSettings() {
        if window == nil { build() }
        selectPage(1)
        show()
    }

    var isMainWindowVisible: Bool {
        guard let window else { return false }
        return window.isVisible && !window.isMiniaturized
    }

    var isMainWindowMiniaturized: Bool { window?.isMiniaturized ?? false }
    var hasUnsavedChanges: Bool { editorView != nil && editorTouched }

    func minimizeMainWindow() {
        window?.miniaturize(nil)
    }

    func refresh() {
        updateSourceFilter()
        reloadList()
        updateFallbackPopup()
        updateSettingsUI()
    }

    private func build() {
        let window = LinkShiftWindow(contentRect: NSRect(origin: .zero, size: RuleMetrics.windowSize),
                                      styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                      backing: .buffered,
                                      defer: false)
        window.title = "Link Shift"
        window.onFindShortcut = { [weak self] in self?.focusSearch() }
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.minSize = RuleMetrics.minWindowSize
        window.center()

        let switcher = PageSwitcher(titles: [L10n.text("Правила"), L10n.text("Настройки")])
        switcher.onSelect = { [weak self] index in self?.selectPage(index) }
        pageSwitcher = switcher

        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(switcher)
        NSLayoutConstraint.activate([
            switcher.leadingAnchor.constraint(equalTo: container.leadingAnchor,
                                              constant: RuleMetrics.contentInset.left),
            switcher.topAnchor.constraint(equalTo: container.topAnchor,
                                          constant: RuleMetrics.contentInset.top)
        ])

        let pageHost = NSView()
        pageHost.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(pageHost)
        NSLayoutConstraint.activate([
            pageHost.leadingAnchor.constraint(equalTo: container.leadingAnchor,
                                              constant: RuleMetrics.contentInset.left),
            pageHost.trailingAnchor.constraint(equalTo: container.trailingAnchor,
                                               constant: -RuleMetrics.contentInset.right),
            pageHost.topAnchor.constraint(equalTo: switcher.bottomAnchor, constant: 16),
            pageHost.bottomAnchor.constraint(equalTo: container.bottomAnchor,
                                             constant: -RuleMetrics.contentInset.bottom)
        ])

        let rules = buildRulesPage()
        rules.translatesAutoresizingMaskIntoConstraints = false
        pageHost.addSubview(rules)
        NSLayoutConstraint.activate([
            rules.leadingAnchor.constraint(equalTo: pageHost.leadingAnchor),
            rules.trailingAnchor.constraint(equalTo: pageHost.trailingAnchor),
            rules.topAnchor.constraint(equalTo: pageHost.topAnchor),
            rules.bottomAnchor.constraint(equalTo: pageHost.bottomAnchor)
        ])
        rulesPage = rules

        let settings = buildSettingsPage()
        settings.translatesAutoresizingMaskIntoConstraints = false
        settings.isHidden = true
        pageHost.addSubview(settings)
        NSLayoutConstraint.activate([
            settings.leadingAnchor.constraint(equalTo: pageHost.leadingAnchor),
            settings.trailingAnchor.constraint(equalTo: pageHost.trailingAnchor),
            settings.topAnchor.constraint(equalTo: pageHost.topAnchor),
            settings.bottomAnchor.constraint(equalTo: pageHost.bottomAnchor)
        ])
        settingsPage = settings

        window.contentView = container
        self.window = window
        updateSettingsUI()
    }

    private func selectPage(_ index: Int) {
        pageSwitcher?.select(index)
        rulesPage?.isHidden = index != 0
        settingsPage?.isHidden = index == 0
    }

    /// Общая шапка обоих разделов: заголовок, подзаголовок и кнопки справа.
    private func buildHeading(title: String, subtitle: String, buttons: [NSButton]) -> NSView {
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 22, weight: .semibold)
        let subtitleLabel = NSTextField(labelWithString: subtitle)
        subtitleLabel.font = .systemFont(ofSize: 13)
        subtitleLabel.textColor = .secondaryLabelColor
        let copy = NSStackView(views: [titleLabel, subtitleLabel])
        copy.orientation = .vertical
        copy.alignment = .leading
        copy.spacing = 3

        var views: [NSView] = [copy, NSView()]
        views.append(contentsOf: buttons)
        let row = NSStackView(views: views)
        row.orientation = .horizontal
        row.alignment = .top
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        return row
    }

    private func makePrimaryButton(_ title: String, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        button.setButtonType(.momentaryPushIn)
        button.bezelColor = .controlAccentColor
        button.contentTintColor = .white
        button.attributedTitle = NSAttributedString(
            string: title,
            attributes: [.foregroundColor: NSColor.white,
                         .font: NSFont.systemFont(ofSize: 14, weight: .medium)]
        )
        button.heightAnchor.constraint(equalToConstant: controlHeight).isActive = true
        return button
    }

    // MARK: - Страница правил

    private func buildRulesPage() -> NSView {
        let addButton = makePrimaryButton(L10n.text("Добавить"), action: #selector(addRule))
        addButton.keyEquivalent = "n"
        addButton.keyEquivalentModifierMask = [.command]

        let moreButton = NSButton(image: RuleIcon.symbol("ellipsis.circle") ?? NSImage(),
                                  target: self,
                                  action: #selector(showMoreActions))
        moreButton.bezelStyle = .rounded
        moreButton.toolTip = L10n.text("Дополнительные действия")
        moreButton.setAccessibilityLabel(L10n.text("Дополнительные действия"))
        moreButton.widthAnchor.constraint(equalToConstant: controlHeight).isActive = true
        moreButton.heightAnchor.constraint(equalToConstant: controlHeight).isActive = true
        self.moreButton = moreButton

        let checkButton = NSButton(title: L10n.text("Проверить ссылку"),
                                   target: self, action: #selector(showRouteCheck))
        checkButton.bezelStyle = .rounded
        checkButton.toolTip = L10n.text("Показать правило и назначение, не открывая ссылку")
        checkButton.heightAnchor.constraint(equalToConstant: controlHeight).isActive = true

        let heading = buildHeading(title: L10n.text("Правила"),
                                   subtitle: L10n.text("Выберите, куда открывать ссылки из приложений."),
                                   buttons: [addButton, checkButton, moreButton])

        let search = NSSearchField()
        search.placeholderString = L10n.text("Поиск по сайту, источнику или назначению")
        search.font = .systemFont(ofSize: 13)
        search.delegate = self
        search.target = self
        search.action = #selector(searchChanged)
        search.sendsSearchStringImmediately = true
        search.setAccessibilityLabel(L10n.text("Поиск правил"))
        search.heightAnchor.constraint(equalToConstant: controlHeight).isActive = true
        search.setContentHuggingPriority(.defaultLow, for: .horizontal)
        self.search = search

        let filter = NSPopUpButton(frame: .zero, pullsDown: false)
        filter.target = self
        filter.action = #selector(sourceFilterChanged)
        filter.setAccessibilityLabel(L10n.text("Фильтр по приложению"))
        filter.heightAnchor.constraint(equalToConstant: controlHeight).isActive = true
        filter.widthAnchor.constraint(equalToConstant: 200).isActive = true
        self.sourceFilter = filter

        let toolbar = NSStackView(views: [search, filter])
        toolbar.orientation = .horizontal
        toolbar.alignment = .centerY
        toolbar.spacing = 10
        toolbar.translatesAutoresizingMaskIntoConstraints = false

        let list = RuleListView()
        list.onSortRequested = { [weak self] sort in
            guard let self else { return }
            if self.sort == sort {
                self.sortAscending.toggle()
            } else {
                self.sort = sort
                self.sortAscending = true
            }
            self.listView?.setSort(self.sort, ascending: self.sortAscending)
            self.reloadList()
        }
        list.onEdit = { [weak self] rule in self?.requestEditing(rule) }
        list.onDelete = { [weak self] rule in self?.delete(rule: rule) }
        list.onUndo = { [weak self] in self?.rulesUndoManager.undo() }
        list.onRedo = { [weak self] in self?.rulesUndoManager.redo() }
        self.listView = list

        let countLabel = NSTextField(labelWithString: "")
        countLabel.font = .systemFont(ofSize: 11)
        countLabel.textColor = .secondaryLabelColor
        self.countLabel = countLabel

        let footer = NSStackView(views: [countLabel, NSView()])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = 12
        footer.translatesAutoresizingMaskIntoConstraints = false

        let page = NSView()
        page.addSubview(heading)
        page.addSubview(toolbar)
        page.addSubview(list)
        page.addSubview(footer)
        NSLayoutConstraint.activate([
            heading.leadingAnchor.constraint(equalTo: page.leadingAnchor),
            heading.trailingAnchor.constraint(equalTo: page.trailingAnchor),
            heading.topAnchor.constraint(equalTo: page.topAnchor),
            toolbar.leadingAnchor.constraint(equalTo: page.leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: page.trailingAnchor),
            toolbar.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 12),
            list.leadingAnchor.constraint(equalTo: page.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: page.trailingAnchor),
            list.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 12),
            list.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -9),
            footer.leadingAnchor.constraint(equalTo: page.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: page.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: page.bottomAnchor)
        ])
        return page
    }

    // MARK: - Страница настроек

    private func buildSettingsPage() -> NSView {
        let heading = buildHeading(title: L10n.text("Настройки"),
                                   subtitle: L10n.text("Запуск и обработка ссылок."),
                                   buttons: [])

        let launch = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleLaunchAtLogin))
        launch.controlSize = .large
        launch.setAccessibilityLabel(L10n.text("Запускать при входе"))
        launchAtLoginButton = launch

        let badge = settingsBadge(L10n.text("Включено"))
        defaultBrowserBadge = badge

        let defaultButton = NSButton(title: L10n.text("Включить Link Shift"),
                                     target: self,
                                     action: #selector(setDefaultBrowser))
        defaultButton.bezelStyle = .rounded
        defaultButton.bezelColor = .controlAccentColor
        defaultButton.contentTintColor = .white
        defaultButton.attributedTitle = NSAttributedString(
            string: L10n.text("Включить Link Shift"),
            attributes: [.foregroundColor: NSColor.white,
                         .font: NSFont.systemFont(ofSize: 13, weight: .medium)]
        )
        defaultButton.heightAnchor.constraint(equalToConstant: 32).isActive = true
        defaultBrowserButton = defaultButton

        let defaultTitle = NSTextField(labelWithString: L10n.text("Обработка ссылок из других приложений"))
        defaultTitle.font = .systemFont(ofSize: 15, weight: .medium)
        let defaultDetail = NSTextField(labelWithString: "")
        defaultDetail.font = .systemFont(ofSize: 12)
        defaultDetail.textColor = .secondaryLabelColor
        defaultDetail.lineBreakMode = .byWordWrapping
        defaultDetail.maximumNumberOfLines = 2
        defaultBrowserTitle = defaultTitle
        defaultBrowserDetail = defaultDetail

        let behavior = NSPopUpButton(frame: .zero, pullsDown: false)
        behavior.addItem(withTitle: L10n.text("Спрашивать, куда открыть"))
        behavior.addItem(withTitle: L10n.text("Открывать автоматически"))
        behavior.target = self
        behavior.action = #selector(unmatchedBehaviorChanged)
        behavior.setAccessibilityLabel(L10n.text("Если правило не найдено"))
        behavior.heightAnchor.constraint(equalToConstant: controlHeight).isActive = true
        behavior.widthAnchor.constraint(equalToConstant: 230).isActive = true
        unmatchedBehaviorPopup = behavior

        let fallback = NSPopUpButton(frame: .zero, pullsDown: false)
        fallback.target = self
        fallback.action = #selector(fallbackChanged)
        fallback.setAccessibilityLabel(L10n.text("Браузер для ссылок без правила"))
        fallback.heightAnchor.constraint(equalToConstant: controlHeight).isActive = true
        fallback.widthAnchor.constraint(equalToConstant: 230).isActive = true
        fallbackPopup = fallback

        let fallbackRow = settingsRow(title: L10n.text("Браузер для ссылок без правила"),
                                      detail: L10n.text("Куда сразу открывать ссылки без подходящего правила."),
                                      control: fallback)
        self.fallbackRow = fallbackRow

        let generalCard = settingsCard(title: L10n.text("Основные"), rows: [
            settingsRow(title: L10n.text("Запускать при входе"),
                        detail: L10n.text("Стартовать вместе с системой."),
                        control: launch)
        ])
        let linksCard = settingsCard(title: L10n.text("Ссылки"), rows: [
            settingsRow(titleStack: NSStackView(views: [defaultTitle, defaultDetail]),
                        control: NSStackView(views: [badge, defaultButton])),
            settingsRow(title: L10n.text("Если правило не найдено"),
                        detail: L10n.text("Что делать, если ни одно правило не подошло."),
                        control: behavior),
            fallbackRow
        ])
        if let inner = linksCard.subviews.compactMap({ $0 as? NSStackView }).first,
           let index = inner.arrangedSubviews.firstIndex(where: { $0 === fallbackRow }), index > 0 {
            fallbackRowSeparator = inner.arrangedSubviews[index - 1]
        }

        let cards = NSStackView(views: [generalCard, linksCard])
        // После удаления сетевых значков в «Основных» осталась одна строка.
        // Две одинаковые по высоте колонки оставляли в ней дыру, поэтому
        // группы идут компактными полноширинными карточками одна под другой.
        cards.orientation = .vertical
        cards.alignment = .leading
        cards.distribution = .fill
        cards.spacing = 16
        cards.translatesAutoresizingMaskIntoConstraints = false
        generalCard.widthAnchor.constraint(equalTo: cards.widthAnchor).isActive = true
        linksCard.widthAnchor.constraint(equalTo: cards.widthAnchor).isActive = true

        let column = NSStackView(views: [cards])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 0
        column.translatesAutoresizingMaskIntoConstraints = false

        let page = NSView()
        let scroll = scrollWrapper(content: column)
        page.addSubview(heading)
        page.addSubview(scroll)
        NSLayoutConstraint.activate([
            heading.leadingAnchor.constraint(equalTo: page.leadingAnchor),
            heading.trailingAnchor.constraint(equalTo: page.trailingAnchor),
            heading.topAnchor.constraint(equalTo: page.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: page.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: page.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 16),
            scroll.bottomAnchor.constraint(equalTo: page.bottomAnchor),
            column.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            cards.widthAnchor.constraint(lessThanOrEqualToConstant: 980),
            cards.widthAnchor.constraint(equalTo: column.widthAnchor).withPriority(.defaultHigh)
        ])
        return page
    }


    /// Прокручиваемое содержимое: колонка растягивается по ширине окна и скроллится по высоте.
    private func scrollWrapper(content: NSView) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        let document = FlippedDocumentView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(content)
        scroll.documentView = document
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            content.topAnchor.constraint(equalTo: document.topAnchor),
            content.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor)
        ])
        return scroll
    }

    private func settingsBadge(_ text: String) -> NSView {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.textColor = .secondaryLabelColor
        let container = RuleCardView(frame: .zero)
        container.fillColor = RulePalette.selection
        container.borderColor = .clear
        container.cornerRadius = 7
        container.translatesAutoresizingMaskIntoConstraints = false
        label.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 10),
            label.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -10),
            label.topAnchor.constraint(equalTo: container.topAnchor, constant: 5),
            label.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -5)
        ])
        return container
    }

    /// Карточка раздела: заголовок 14/500, линия под ним, строки по 76.
    private func settingsCard(title: String, rows: [NSView]) -> NSView {
        let card = RuleCardView(frame: .zero)
        card.fillColor = RulePalette.card
        card.cornerRadius = 11
        card.translatesAutoresizingMaskIntoConstraints = false

        let heading = NSTextField(labelWithString: title)
        heading.font = .systemFont(ofSize: 14, weight: .medium)
        heading.translatesAutoresizingMaskIntoConstraints = false

        let inner = NSStackView()
        inner.orientation = .vertical
        inner.alignment = .leading
        inner.distribution = .fill
        inner.spacing = 0
        inner.detachesHiddenViews = true
        inner.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(inner)
        NSLayoutConstraint.activate([
            inner.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 20),
            inner.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -20),
            inner.topAnchor.constraint(equalTo: card.topAnchor, constant: 16),
            inner.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -8)
        ])

        inner.addArrangedSubview(heading)
        heading.widthAnchor.constraint(equalTo: inner.widthAnchor).isActive = true
        inner.setCustomSpacing(12, after: heading)

        let headLine = RuleLineView()
        inner.addArrangedSubview(headLine)
        headLine.widthAnchor.constraint(equalTo: inner.widthAnchor).isActive = true

        for (index, row) in rows.enumerated() {
            inner.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: inner.widthAnchor).isActive = true
            if index < rows.count - 1 {
                let line = RuleLineView()
                inner.addArrangedSubview(line)
                line.widthAnchor.constraint(equalTo: inner.widthAnchor).isActive = true
            }
        }
        return card
    }

    private func settingsRow(title: String, detail: String, control: NSView) -> NSView {
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 15, weight: .medium)
        let detailLabel = NSTextField(labelWithString: detail)
        detailLabel.font = .systemFont(ofSize: 12)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.maximumNumberOfLines = 2
        let copy = NSStackView(views: [titleLabel, detailLabel])
        return settingsRow(titleStack: copy, control: control)
    }

    private func settingsRow(titleStack: NSStackView, control: NSView) -> NSView {
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 3
        titleStack.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let row = NSStackView(views: [titleStack, NSView(), control])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 14
        row.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 76).isActive = true
        row.edgeInsets = NSEdgeInsets(top: 14, left: 0, bottom: 14, right: 0)
        return row
    }

    private func updateSettingsUI() {
        launchAtLoginButton?.state = SMAppService.mainApp.status == .enabled ? .on : .off

        let isDefault = isDefaultBrowser?() ?? false
        defaultBrowserBadge?.isHidden = !isDefault
        defaultBrowserButton?.isHidden = isDefault
        if isDefault {
            defaultBrowserDetail?.stringValue = L10n.text("Link Shift получает ссылки http и https и направляет их по правилам.")
        } else {
            let current = systemBrowserName?() ?? L10n.text("другой браузер")
            defaultBrowserDetail?.stringValue = L10n.format("Сейчас ссылки из других приложений открывает %@. Правила Link Shift не применяются.", current)
        }
        let automatic = storage.settings.unmatchedRuleBehavior == .openBrowser
        unmatchedBehaviorPopup?.selectItem(at: automatic ? 1 : 0)
        fallbackRow?.isHidden = !automatic
        fallbackRowSeparator?.isHidden = !automatic
    }

    @objc private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
                storage.log("автозапуск выключен")
            } else {
                try service.register()
                storage.log("автозапуск включён")
            }
        } catch {
            storage.log("автозапуск: ошибка \(error.localizedDescription)")
            Toast.show(L10n.text("Не удалось изменить автозапуск"), detail: error.localizedDescription)
        }
        updateSettingsUI()
    }

    @objc private func setDefaultBrowser() {
        onSetDefaultBrowser?()
        updateSettingsUI()
    }

    @objc private func unmatchedBehaviorChanged() {
        guard let popup = unmatchedBehaviorPopup else { return }
        if popup.indexOfSelectedItem == 1 {
            let browsers = BrowserCatalog.installed()
            guard !browsers.isEmpty else {
                presentError(L10n.text("Не нашёл ни одного браузера"))
                updateSettingsUI()
                return
            }
            let saved = storage.settings.fallbackBrowserBundleID
            let hasSavedBrowser = saved.map { id in browsers.contains { $0.bundleID == id } } ?? false
            if !hasSavedBrowser {
                // Автоматический режим без доступного браузера не имеет смысла.
                // Выбираем первый установленный явно и сразу показываем его в списке.
                guard storage.updateFallbackBrowser(browsers[0].bundleID) else {
                    presentError(storage.lastError ?? L10n.text("Не удалось сохранить настройку"))
                    updateSettingsUI()
                    return
                }
                updateFallbackPopup()
                storage.log("браузер для ссылок без правила: \(browsers[0].bundleID)")
            }
            guard storage.updateUnmatchedRuleBehavior(.openBrowser) else {
                presentError(storage.lastError ?? L10n.text("Не удалось сохранить настройку"))
                updateSettingsUI()
                return
            }
            storage.log("режим без правила: открывать автоматически")
        } else {
            guard storage.updateUnmatchedRuleBehavior(.ask) else {
                presentError(storage.lastError ?? L10n.text("Не удалось сохранить настройку"))
                updateSettingsUI()
                return
            }
            storage.log("режим без правила: спрашивать")
        }
        updateSettingsUI()
    }

    private func updateFallbackPopup() {
        guard let popup = fallbackPopup else { return }
        popup.removeAllItems()
        let browsers = BrowserCatalog.installed()
        for browser in browsers {
            popup.addItem(withTitle: browser.name)
            if let item = popup.lastItem, let icon = BrowserCatalog.icon(forBundleID: browser.bundleID) {
                icon.size = NSSize(width: 16, height: 16)
                item.image = icon
            }
        }
        if let fallback = storage.settings.fallbackBrowserBundleID,
           let index = browsers.firstIndex(where: { $0.bundleID == fallback }) {
            popup.selectItem(at: index)
        } else if let fallback = storage.settings.fallbackBrowserBundleID {
            // Браузер вне встроенного каталога всё ещё можно открыть по Bundle ID.
            // Не подменяем его молча первым пунктом списка.
            popup.addItem(withTitle: BrowserCatalog.displayName(forBundleID: fallback))
            if let item = popup.lastItem, let icon = BrowserCatalog.icon(forBundleID: fallback) {
                icon.size = NSSize(width: 16, height: 16)
                item.image = icon
            }
            popup.selectItem(at: popup.numberOfItems - 1)
        } else if !browsers.isEmpty {
            popup.selectItem(at: 0)
        }
    }

    @objc private func fallbackChanged() {
        guard let popup = fallbackPopup else { return }
        let browsers = BrowserCatalog.installed()
        guard browsers.indices.contains(popup.indexOfSelectedItem) else { return }
        guard storage.updateFallbackBrowser(browsers[popup.indexOfSelectedItem].bundleID) else {
            presentError(storage.lastError ?? L10n.text("Не удалось сохранить настройку"))
            updateFallbackPopup()
            return
        }
        storage.log("браузер для ссылок без правила: \(browsers[popup.indexOfSelectedItem].bundleID)")
    }

    // MARK: - Список правил

    private func updateSourceFilter() {
        guard let sourceFilter else { return }
        let selectedID = sourceFilter.selectedItem?.representedObject as? String ?? RuleListModel.anySourceKey
        sourceFilter.removeAllItems()
        sourceFilter.addItem(withTitle: L10n.text("Все приложения"))
        sourceFilter.lastItem?.representedObject = RuleListModel.anySourceKey

        var names: [String: String] = [:]
        for app in AppLinkResolver.allApplications() {
            names[app.bundleID] = app.name
        }
        for rule in storage.rules {
            if let bundleID = rule.sourceBundleID {
                names[bundleID] = rule.sourceName ?? names[bundleID] ?? BrowserCatalog.displayName(forBundleID: bundleID)
            }
        }
        for (bundleID, name) in names.sorted(by: { $0.value.localizedStandardCompare($1.value) == .orderedAscending }) {
            sourceFilter.addItem(withTitle: name)
            sourceFilter.lastItem?.representedObject = bundleID
            sourceFilter.lastItem?.image = RuleIcon.application(bundleID, size: 16)
        }
        if let index = sourceFilter.itemArray.firstIndex(where: { ($0.representedObject as? String) == selectedID }) {
            sourceFilter.selectItem(at: index)
        } else {
            sourceFilter.selectItem(at: 0)
        }
    }

    @objc private func sourceFilterChanged() { reloadList() }
    @objc private func searchChanged() { reloadList() }

    func controlTextDidChange(_ obj: Notification) {
        let editor = obj.object as AnyObject?
        if editor === editorSiteField || editor === editorPathField {
            editorTouched = true
            validateEditor()
            return
        }
        if editor === search {
            reloadList()
        }
    }

    private func reloadList() {
        guard let listView else { return }
        let query = search?.stringValue ?? ""
        let selected = sourceFilter?.selectedItem?.representedObject as? String
        let filter = selected == RuleListModel.anySourceKey ? nil : selected
        let groups = RuleListModel.groups(from: storage.rules,
                                          query: query,
                                          sourceFilter: filter,
                                          sort: sort,
                                          ascending: sortAscending)

        let isFiltering = !query.trimmingCharacters(in: .whitespaces).isEmpty || filter != nil
        let empty = groups.isEmpty ? makeEmptyState(filtered: isFiltering) : nil
        listView.render(groups: groups,
                        editor: editorView,
                        editorGroupKey: editorGroupKey,
                        empty: empty)
        listView.setSort(sort, ascending: sortAscending)

        let sourceCount = Set(storage.rules.map { $0.sourceBundleID ?? RuleListModel.anySourceKey }).count
        if isFiltering {
            let visible = groups.reduce(0) { $0 + $1.rules.count }
            countLabel?.stringValue = L10n.format("%@ из %@ правил",
                                                  String(visible),
                                                  String(storage.rules.count))
        } else {
            let rules = RuleListModel.counter(storage.rules.count,
                                              singular: "Счётчик: правило",
                                              few: "Счётчик: правила",
                                              many: "Счётчик: правил")
            let apps = RuleListModel.counter(sourceCount,
                                             singular: "Счётчик: приложение",
                                             few: "Счётчик: приложения",
                                             many: "Счётчик: приложений")
            countLabel?.stringValue = "\(storage.rules.count) \(rules) · \(sourceCount) \(apps)"
        }
        if editorView != nil {
            validateEditor()
        }
    }

    private func makeEmptyState(filtered: Bool) -> NSView {
        let icon = NSImageView(image: RuleIcon.symbol(filtered ? "magnifyingglass" : "arrow.left.arrow.right") ?? NSImage())
        icon.contentTintColor = .tertiaryLabelColor
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.heightAnchor.constraint(equalToConstant: 26).isActive = true

        let title = NSTextField(labelWithString: filtered ? L10n.text("Ничего не найдено") : L10n.text("Пока нет правил"))
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        title.alignment = .center

        let detail = NSTextField(labelWithString: filtered
            ? L10n.text("Измените запрос или сбросьте фильтр по приложению.")
            : L10n.text("Без правил действует настройка «Если правило не найдено». Добавьте первое правило."))
        detail.font = .systemFont(ofSize: 12)
        detail.textColor = .secondaryLabelColor
        detail.alignment = .center
        detail.lineBreakMode = .byWordWrapping
        detail.maximumNumberOfLines = 3

        let button = filtered
            ? NSButton(title: L10n.text("Сбросить поиск"), target: self, action: #selector(resetSearch))
            : makePrimaryButton(L10n.text("Добавить правило"), action: #selector(addRule))
        button.bezelStyle = .rounded
        button.heightAnchor.constraint(equalToConstant: 30).isActive = true

        let stack = NSStackView(views: [icon, title, detail, button])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 7
        detail.widthAnchor.constraint(lessThanOrEqualToConstant: 380).isActive = true
        return stack
    }

    /// ⌘F: раздел «Правила», курсор в поиске, прошлый запрос выделен целиком.
    private func focusSearch() {
        selectPage(0)
        guard let window, let search else { return }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(search)
        (search.currentEditor() as? NSTextView)?.selectAll(nil)
    }

    @objc private func resetSearch() {
        search?.stringValue = ""
        sourceFilter?.selectItem(at: 0)
        reloadList()
    }

    // MARK: - Редактор правила

    @objc private func addRule() {
        guard confirmDiscardIfNeeded() else { return }
        quickAdd.present(parent: window) { [weak self] result in
            switch result {
            case .cancel:
                break
            case .manual:
                self?.beginEditing(rule: nil)
            case .draft(let draft, let pathPattern):
                self?.beginEditing(rule: nil, draft: draft, pathPattern: pathPattern)
            }
        }
    }

    @objc private func showRouteCheck() {
        routeChecker.show(relativeTo: window)
    }

    private func requestEditing(_ rule: Rule) {
        if editingRule?.id == rule.id, editorView != nil { return }
        guard confirmDiscardIfNeeded() else { return }
        beginEditing(rule: rule)
    }

    private func confirmDiscardIfNeeded() -> Bool {
        guard editorView != nil, editorTouched else { return true }
        let alert = NSAlert()
        alert.messageText = L10n.text("Отменить несохранённые изменения?")
        alert.informativeText = L10n.text("Введённые сайт, путь и выбранные приложения будут потеряны.")
        alert.addButton(withTitle: L10n.text("Продолжить без сохранения"))
        alert.addButton(withTitle: L10n.text("Вернуться к правилу"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func beginEditing(rule: Rule?, draft: LinkDraft? = nil, pathPattern: String? = nil) {
        editingRule = rule
        sourceOptions = AppLinkResolver.allApplications().map { (name: $0.name, bundleID: $0.bundleID) }
        if let sourceID = rule?.sourceBundleID,
           !sourceOptions.contains(where: { $0.bundleID == sourceID }) {
            sourceOptions.append((name: rule?.sourceName ?? BrowserCatalog.displayName(forBundleID: sourceID),
                                  bundleID: sourceID))
        }
        var sourceItems = [ChooserItem(title: L10n.text("любое приложение"),
                                       subtitle: nil,
                                       bundleID: nil,
                                       icon: ChooserIcon.anyApplication(),
                                       payload: -1)]
        sourceItems += sourceOptions.enumerated().map { index, item in
            ChooserItem(title: item.name, subtitle: item.bundleID, bundleID: item.bundleID,
                        icon: ChooserIcon.app(item.bundleID), payload: index)
        }
        let presetSource: Int = rule?.sourceBundleID.flatMap { id in
            sourceOptions.firstIndex { $0.bundleID == id }
        } ?? {
            guard let selected = sourceFilter?.selectedItem?.representedObject as? String,
                  selected != RuleListModel.anySourceKey else { return -1 }
            return sourceOptions.firstIndex { $0.bundleID == selected } ?? -1
        }()
        let sourceChooser = SearchChooser(items: sourceItems, selectedPayload: presetSource) { [weak self] in
            self?.editorTouched = true
            self?.validateEditor()
        }
        sourceChooser.accessibilityLabel = L10n.text("Источник")
        editorSourceChooser = sourceChooser

        targetOptions = []
        targetTitles = []
        for browser in BrowserCatalog.installed() where browser.bundleID != Bundle.main.bundleIdentifier {
            targetOptions.append(.browser(browser.bundleID))
            targetTitles.append(browser.name)
        }
        for integration in AppIntegrations.installed() {
            targetOptions.append(.application(integration.bundleID, scheme: integration.urlScheme))
            targetTitles.append(L10n.format("%@ (приложение)", integration.name))
        }
        if let rule, !targetOptions.contains(rule.destination) {
            targetOptions.append(rule.destination)
            let name = BrowserCatalog.displayName(forBundleID: rule.destination.bundleID)
            if rule.destination.kind == .application {
                targetTitles.append(AppIntegrations.isAvailable(rule.destination)
                                    ? L10n.format("%@ (приложение)", name)
                                    : L10n.format("%@ (не поддерживается)", name))
            } else {
                targetTitles.append(name)
            }
        }
        let targetItems = targetOptions.indices.map { index in
            ChooserItem(title: targetTitles[index],
                        subtitle: targetOptions[index].bundleID,
                        bundleID: targetOptions[index].bundleID,
                        icon: ChooserIcon.app(targetOptions[index].bundleID),
                        payload: index)
        }
        let presetTarget = rule.flatMap { inline in targetOptions.firstIndex(of: inline.destination) } ?? 0
        let targetChooser = SearchChooser(items: targetItems, selectedPayload: presetTarget) { [weak self] in
            self?.editorTouched = true
            self?.validateEditor()
        }
        targetChooser.accessibilityLabel = L10n.text("Открывать в")
        editorTargetChooser = targetChooser

        let site = NSTextField(string: rule?.host ?? draft?.host ?? "")
        site.placeholderString = L10n.text("пример.ком")
        site.font = .systemFont(ofSize: 13)
        site.heightAnchor.constraint(equalToConstant: 30).isActive = true
        site.target = self
        site.action = #selector(editorFieldChanged)
        site.delegate = self
        site.setAccessibilityLabel(L10n.text("Сайт"))
        editorSiteField = site

        let path = NSTextField(string: rule?.pathPattern ?? pathPattern ?? "")
        path.placeholderString = L10n.text("любой путь")
        path.font = .systemFont(ofSize: 13)
        path.heightAnchor.constraint(equalToConstant: 30).isActive = true
        path.target = self
        path.action = #selector(editorFieldChanged)
        path.delegate = self
        path.setAccessibilityLabel(L10n.text("Путь"))
        path.toolTip = L10n.text("Шаблон пути: * внутри сегмента, ** через /")
        editorPathField = path
        let save = makePrimaryButton(L10n.text("Сохранить"), action: #selector(saveEditor))
        save.keyEquivalent = "\r"
        editorSaveButton = save
        let cancel = NSButton(title: L10n.text("Отмена"), target: self, action: #selector(cancelEditing))
        cancel.bezelStyle = .rounded
        cancel.heightAnchor.constraint(equalToConstant: controlHeight).isActive = true

        let actions = NSStackView(views: [save, cancel])
        actions.orientation = .horizontal
        actions.alignment = .centerY
        actions.spacing = 8
        // Ширина по кнопкам: иначе стек забирает всю слабину строки и кнопки уезжают от правого края.
        let actionsWidth = ceil(save.fittingSize.width) + 8 + ceil(cancel.fittingSize.width)
        actions.widthAnchor.constraint(equalToConstant: actionsWidth).isActive = true

        let title = NSTextField(labelWithString: rule == nil
                                ? L10n.text("Новое правило")
                                : L10n.text("Редактирование правила"))
        title.font = .systemFont(ofSize: 11, weight: .semibold)
        title.textColor = .secondaryLabelColor

        let error = NSTextField(labelWithString: "")
        error.font = .systemFont(ofSize: 11)
        error.textColor = RulePalette.errorText
        error.isHidden = true
        error.maximumNumberOfLines = 2
        editorErrorLabel = error

        let siteField = labelledField(L10n.text("Сайт"), control: site)
        let pathField = labelledField(L10n.text("Путь"), control: path)
        let sourceField = labelledField(L10n.text("Источник"), control: sourceChooser.button)
        let targetField = labelledField(L10n.text("Открывать в"), control: targetChooser.button)

        let grid = editorGrid(fields: [siteField, pathField, sourceField, targetField], actions: actions)

        let block = NSView()
        block.translatesAutoresizingMaskIntoConstraints = false
        title.translatesAutoresizingMaskIntoConstraints = false
        grid.translatesAutoresizingMaskIntoConstraints = false
        error.translatesAutoresizingMaskIntoConstraints = false
        block.addSubview(title)
        block.addSubview(grid)
        block.addSubview(error)
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: block.leadingAnchor, constant: RuleMetrics.sideInset),
            title.topAnchor.constraint(equalTo: block.topAnchor, constant: 10),
            grid.leadingAnchor.constraint(equalTo: block.leadingAnchor, constant: RuleMetrics.sideInset),
            grid.trailingAnchor.constraint(equalTo: block.trailingAnchor, constant: -RuleMetrics.sideInset),
            grid.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 8),
            error.leadingAnchor.constraint(equalTo: grid.leadingAnchor),
            error.trailingAnchor.constraint(lessThanOrEqualTo: grid.trailingAnchor),
            error.topAnchor.constraint(equalTo: grid.bottomAnchor, constant: 7),
            error.bottomAnchor.constraint(equalTo: block.bottomAnchor, constant: -12)
        ])
        editorTouched = false
        editorView = block
        editorGroupKey = rule.map { $0.sourceBundleID ?? RuleListModel.anySourceKey }
        reloadList()
        window?.makeFirstResponder(site)
    }

    /// Редактор в два ряда: сайт и путь сверху, источник и назначение снизу.
    /// На минимальной ширине 760 это оставляет каждому полю около 240 пунктов
    /// вместо прежних 100-160, а кнопки остаются у правого края.
    private func editorGrid(fields: [NSView], actions: NSView) -> NSView {
        let gap: CGFloat = 12
        let fieldHeight: CGFloat = controlHeight + 17
        let rows = stride(from: 0, to: fields.count, by: 2).map { start -> NSStackView in
            let row = NSStackView(views: Array(fields[start..<min(start + 2, fields.count)]))
            row.orientation = .horizontal
            row.alignment = .top
            row.distribution = .fillEqually
            row.spacing = 10
            row.translatesAutoresizingMaskIntoConstraints = false
            for field in row.arrangedSubviews { field.translatesAutoresizingMaskIntoConstraints = false }
            return row
        }
        let fieldsStack = NSStackView(views: rows)
        fieldsStack.orientation = .vertical
        fieldsStack.alignment = .leading
        fieldsStack.spacing = 10
        fieldsStack.translatesAutoresizingMaskIntoConstraints = false
        for row in rows { row.widthAnchor.constraint(equalTo: fieldsStack.widthAnchor).isActive = true }
        actions.setContentHuggingPriority(.required, for: .horizontal)
        actions.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        actions.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(fieldsStack)
        row.addSubview(actions)
        var constraints = [
            fieldsStack.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            fieldsStack.topAnchor.constraint(equalTo: row.topAnchor),
            fieldsStack.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            fieldsStack.trailingAnchor.constraint(equalTo: actions.leadingAnchor, constant: -gap),
            actions.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            actions.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            actions.heightAnchor.constraint(equalToConstant: controlHeight)
        ]
        if let first = rows.first {
            constraints.append(first.heightAnchor.constraint(equalToConstant: fieldHeight))
        }
        NSLayoutConstraint.activate(constraints)
        return row
    }

    private func labelledField(_ title: String, control: NSView) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        control.heightAnchor.constraint(equalToConstant: controlHeight).isActive = true
        let stack = NSStackView(views: [label, control])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        control.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        return stack
    }

    @objc private func editorFieldChanged() { validateEditor() }

    private func editorValues() -> (host: String?, path: String?, sourceIndex: Int) {
        let rawSite = (editorSiteField?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rawPath = (editorPathField?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let host = rawSite.isEmpty ? nil : Rule.normalizeHost(rawSite)
        let path = rawPath.isEmpty ? nil : Rule.normalizePathPattern(rawPath)
        let sourceIndex = editorSourceChooser?.selection?.payload ?? -1
        return (host, path, sourceIndex)
    }

    private func validateEditor() {
        guard let editorErrorLabel, let save = editorSaveButton else { return }
        let (host, path, sourceIndex) = editorValues()
        let sourceID = sourceOptions.indices.contains(sourceIndex) ? sourceOptions[sourceIndex].bundleID : nil
        let duplicate = storage.existingRule(host: host, pathPattern: path, sourceBundleID: sourceID)
        let isDuplicate = duplicate.map { $0.id != editingRule?.id } ?? false
        let targetIndex = editorTargetChooser?.selection?.payload ?? -1
        let destination = targetOptions.indices.contains(targetIndex) ? targetOptions[targetIndex] : nil
        let isUnsupported = destination.map {
            $0.kind == .application && !AppIntegrations.isAvailable($0)
        } ?? false

        if isDuplicate, let duplicate {
            editorErrorLabel.stringValue = L10n.format("Такое правило уже есть: %@. Измените путь или источник.",
                                                       describe(duplicate))
            // До первого ввода это подсказка о состоянии списка, а не ошибка ввода.
            editorErrorLabel.textColor = editorTouched ? RulePalette.errorText : .secondaryLabelColor
            editorErrorLabel.isHidden = false
        } else if isUnsupported {
            editorErrorLabel.stringValue = L10n.text("Это приложение не поддерживает выбранный способ открытия. Выберите браузер или проверенную интеграцию.")
            editorErrorLabel.textColor = RulePalette.errorText
            editorErrorLabel.isHidden = false
        } else if host == nil && path == nil && editorTouched {
            editorErrorLabel.stringValue = L10n.text("Без сайта и пути правило перехватит все ссылки.")
            editorErrorLabel.textColor = RulePalette.warningText
            editorErrorLabel.isHidden = false
        } else {
            editorErrorLabel.isHidden = true
        }
        stylePrimary(save, isEnabled: !isDuplicate && !isUnsupported)
    }

    private func stylePrimary(_ button: NSButton, isEnabled: Bool) {
        button.isEnabled = isEnabled
        button.bezelColor = isEnabled ? .controlAccentColor : nil
        button.attributedTitle = NSAttributedString(
            string: button.title,
            attributes: [.foregroundColor: isEnabled ? NSColor.white : NSColor.labelColor,
                         .font: NSFont.systemFont(ofSize: 13, weight: .medium)]
        )
    }

    private func describe(_ rule: Rule) -> String {
        let site = (rule.host ?? L10n.text("любой сайт")) + (rule.pathPattern ?? "")
        if let source = rule.sourceName ?? rule.sourceBundleID {
            return L10n.format("%@ из %@", site, source)
        }
        return site
    }

    @objc private func saveEditor() {
        guard let targetIndex = editorTargetChooser?.selection?.payload,
              targetOptions.indices.contains(targetIndex) else {
            presentError(L10n.text("Выберите, куда открывать ссылку"))
            return
        }
        let (host, path, sourceIndex) = editorValues()
        let sourceID = sourceOptions.indices.contains(sourceIndex) ? sourceOptions[sourceIndex].bundleID : nil
        let sourceName = sourceOptions.indices.contains(sourceIndex) ? sourceOptions[sourceIndex].name : nil
        let destination = targetOptions[targetIndex]
        guard destination.kind != .application || AppIntegrations.isAvailable(destination) else {
            presentError(L10n.text("Это приложение не поддерживает выбранный способ открытия. Выберите браузер или проверенную интеграцию."))
            return
        }
        if let duplicate = storage.existingRule(host: host, pathPattern: path, sourceBundleID: sourceID),
           duplicate.id != editingRule?.id {
            editorTouched = true
            validateEditor()
            presentError(L10n.format("Такое правило уже есть: %@. Измените путь или источник.",
                                     describe(duplicate)))
            return
        }

        if let rule = editingRule {
            guard storage.update(id: rule.id,
                                 host: host,
                                 pathPattern: path,
                                 sourceBundleID: sourceID,
                                 sourceName: sourceName,
                                 destination: destination) else {
                presentError(storage.lastError ?? L10n.text("Не удалось сохранить правило"))
                return
            }
            let site = host ?? L10n.text("любой сайт")
            let source = sourceID.map { " из \($0)" } ?? ""
            storage.log("правило изменено: \(site)\(source) -> \(destination.bundleID)")
            if let updated = storage.rules.first(where: { $0.id == rule.id }) {
                registerRuleSnapshot(rule, inverse: updated, actionName: L10n.text("Изменить правило"))
            }
        } else {
            guard let created = storage.add(host: host,
                                            sourceBundleID: sourceID,
                                            sourceName: sourceName,
                                            destination: destination,
                                            pathPattern: path) else {
                presentError(storage.lastError ?? L10n.text("Не удалось сохранить правило"))
                return
            }
            storage.log("правило создано: \(created.logLabel) -> \(created.destination.bundleID)")
            if let index = storage.rules.firstIndex(where: { $0.id == created.id }) {
                registerCreatedRuleUndo(created, at: index)
            }
            let createdID = created.id
            finishEditing()
            listView?.select(ruleID: createdID)
            return
        }
        finishEditing()
    }

    /// Снимки старого и нового состояния регистрируют друг друга: UndoManager
    /// во время отмены автоматически превращает регистрацию в повтор.
    private func registerRuleSnapshot(_ snapshot: Rule, inverse: Rule, actionName: String) {
        rulesUndoManager.registerUndo(withTarget: self) { target in
            target.applyRuleSnapshot(snapshot, inverse: inverse, actionName: actionName)
        }
        rulesUndoManager.setActionName(actionName)
    }

    private func applyRuleSnapshot(_ snapshot: Rule, inverse: Rule, actionName: String) {
        guard storage.replace(snapshot) else {
            presentError(storage.lastError ?? L10n.text("Не удалось вернуть правило"))
            return
        }
        reloadList()
        listView?.select(ruleID: snapshot.id)
        registerRuleSnapshot(inverse, inverse: snapshot, actionName: actionName)
    }

    private func registerCreatedRuleUndo(_ rule: Rule, at index: Int) {
        rulesUndoManager.registerUndo(withTarget: self) { target in
            target.undoCreatedRule(rule, at: index)
        }
        rulesUndoManager.setActionName(L10n.text("Создать правило"))
    }

    private func undoCreatedRule(_ rule: Rule, at index: Int) {
        guard storage.remove(id: rule.id) else {
            presentError(storage.lastError ?? L10n.text("Не удалось удалить правило"))
            return
        }
        listView?.clearSelection()
        reloadList()
        rulesUndoManager.registerUndo(withTarget: self) { target in
            target.redoCreatedRule(rule, at: index)
        }
        rulesUndoManager.setActionName(L10n.text("Создать правило"))
    }

    private func redoCreatedRule(_ rule: Rule, at index: Int) {
        guard storage.restore(rule, at: index) else {
            presentError(storage.lastError ?? L10n.text("Не удалось вернуть правило"))
            return
        }
        reloadList()
        listView?.select(ruleID: rule.id)
        registerCreatedRuleUndo(rule, at: index)
    }

    @objc private func cancelEditing() {
        finishEditing()
    }

    private func finishEditing() {
        editorView = nil
        editorSiteField = nil
        editorPathField = nil
        editorSourceChooser = nil
        editorTargetChooser = nil
        editorErrorLabel = nil
        editorSaveButton = nil
        editingRule = nil
        editorGroupKey = nil
        reloadList()
        window?.makeFirstResponder(listView)
    }

    private func delete(rule: Rule) {
        guard let index = storage.rules.firstIndex(where: { $0.id == rule.id }) else { return }
        guard removeRule(rule, at: index) else { return }
        Toast.show(L10n.text("Правило удалено"), detail: L10n.text("⌘Z - вернуть"))
    }

    /// Удаление и возврат идут через один и тот же механизм: каждое действие
    /// регистрирует обратное, поэтому ⌘Z и ⇧⌘Z работают в обе стороны.
    @discardableResult
    private func removeRule(_ rule: Rule, at index: Int) -> Bool {
        guard storage.remove(id: rule.id) else {
            presentError(storage.lastError ?? L10n.text("Не удалось удалить правило"))
            return false
        }
        storage.log("правило удалено: \(rule.logLabel)")
        listView?.clearSelection()
        reloadList()
        rulesUndoManager.registerUndo(withTarget: self) { target in
            target.restoreRule(rule, at: index)
        }
        rulesUndoManager.setActionName(L10n.text("Удалить правило"))
        return true
    }

    private func restoreRule(_ rule: Rule, at index: Int) {
        guard storage.restore(rule, at: index) else {
            presentError(storage.lastError ?? L10n.text("Не удалось вернуть правило"))
            return
        }
        storage.log("правило возвращено: \(rule.logLabel)")
        reloadList()
        listView?.select(ruleID: rule.id)
        rulesUndoManager.registerUndo(withTarget: self) { target in
            target.removeRule(rule, at: index)
        }
        rulesUndoManager.setActionName(L10n.text("Удалить правило"))
    }

    // MARK: - Дополнительные действия

    @objc private func showMoreActions() {
        guard let moreButton else { return }
        makeMoreMenu().popUp(positioning: nil,
                             at: NSPoint(x: 0, y: moreButton.bounds.minY),
                             in: moreButton)
    }

    private func makeMoreMenu() -> NSMenu {
        let menu = NSMenu()
        let importItem = menu.addItem(withTitle: L10n.text("Импортировать правила…"), action: #selector(importRules), keyEquivalent: "")
        importItem.target = self
        let exportItem = menu.addItem(withTitle: L10n.text("Экспортировать правила…"), action: #selector(exportRules), keyEquivalent: "")
        exportItem.target = self
        menu.addItem(.separator())
        let folderItem = menu.addItem(withTitle: L10n.text("Открыть папку с данными"), action: #selector(revealFolder), keyEquivalent: "")
        folderItem.target = self
        menu.addItem(.separator())
        let deleteAllItem = menu.addItem(withTitle: L10n.text("Удалить все правила…"), action: #selector(removeAll), keyEquivalent: "")
        deleteAllItem.target = self
        deleteAllItem.isEnabled = !storage.rules.isEmpty
        return menu
    }

    @objc private func removeAll() {
        guard !storage.rules.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = L10n.text("Удалить все правила?")
        alert.informativeText = L10n.text("Действие необратимо, но правила можно сохранить через экспорт.")
        alert.addButton(withTitle: L10n.text("Удалить"))
        alert.addButton(withTitle: L10n.text("Отмена"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard storage.removeAll() else {
            presentError(storage.lastError ?? L10n.text("Не удалось удалить правила"))
            return
        }
        rulesUndoManager.removeAllActions()
        reloadList()
    }

    @objc private func exportRules() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "linkswitch-rules.json"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try storage.export(to: url)
        } catch {
            presentError(L10n.format("Экспорт не удался: %@", error.localizedDescription))
        }
    }

    @objc private func importRules() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let preview = try storage.importPreview(from: url)
            if preview.replaced > 0 {
                let alert = NSAlert()
                alert.messageText = L10n.text("Импорт заменит существующие правила")
                alert.informativeText = L10n.format("Будет добавлено: %@. Будет заменено: %@. Продолжить?",
                                                    String(preview.added), String(preview.replaced))
                alert.addButton(withTitle: L10n.text("Импортировать"))
                alert.addButton(withTitle: L10n.text("Отмена"))
                guard alert.runModal() == .alertFirstButtonReturn else { return }
            }
            let result = try storage.importRulesWithSummary(from: url)
            rulesUndoManager.removeAllActions()
            refresh()
            Toast.show(L10n.text("Импорт завершён"),
                       detail: L10n.format("Добавлено: %@, заменено: %@",
                                           String(result.added), String(result.replaced)))
        } catch {
            presentError(L10n.format("Импорт не удался: %@", error.localizedDescription))
        }
    }

    @objc private func revealFolder() {
        NSWorkspace.shared.open(storage.directory)
    }

    // MARK: - Служебное

    /// Пока открыто хотя бы одно окно Link Shift, оно доступно через Dock и Cmd-Tab.
    private func updateActivationPolicy() {
        let hasOpenWindow = window != nil
        let policy: NSApplication.ActivationPolicy = hasOpenWindow ? .regular : .accessory
        guard NSApp.activationPolicy() != policy else { return }
        guard NSApp.setActivationPolicy(policy) else {
            storage.log("не удалось изменить политику активации (\(policy.rawValue))")
            return
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender === window ? confirmDiscardIfNeeded() : true
    }

    func windowWillClose(_ notification: Notification) {
        guard let closingWindow = notification.object as? NSWindow else { return }
        if window === closingWindow {
            window = nil
        }
        updateActivationPolicy()
    }

    private func presentError(_ text: String) {
        let alert = NSAlert()
        alert.messageText = L10n.text("Link Shift")
        alert.informativeText = text
        alert.runModal()
    }
}


extension NSLayoutConstraint {
    /// Удобная установка приоритета в цепочке.
    func withPriority(_ priority: NSLayoutConstraint.Priority) -> NSLayoutConstraint {
        self.priority = priority
        return self
    }
}
