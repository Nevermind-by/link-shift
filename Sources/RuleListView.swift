import AppKit

/// Цвета окна. Динамические, чтобы смена темы не оставляла старые оттенки.
enum RulePalette {
    static let card = dynamic(dark: (0.188, 0.176, 0.180), light: (1, 1, 1))
    static let cardHead = dynamic(dark: (0.165, 0.153, 0.157), light: (0.980, 0.976, 0.984))
    static let hover = dynamic(dark: (0.235, 0.222, 0.228), light: (0.955, 0.951, 0.964))
    static let selection = dynamic(dark: (0.255, 0.239, 0.247), light: (0.878, 0.898, 0.941))
    static let control = dynamic(dark: (0.118, 0.110, 0.114), light: (1, 1, 1))
    /// Текст ошибок и предупреждений. Системные systemRed и systemOrange для
    /// мелкого текста дают 1,9-3,8:1 на светлых подложках, поэтому в светлой теме
    /// берём затемнённые варианты, а в тёмной - осветлённый красный.
    static let errorText = dynamic(dark: (1.0, 0.55, 0.51), light: (0.70, 0.15, 0.12))
    static let warningText = dynamic(dark: (0.941, 0.592, 0.282), light: (0.59, 0.294, 0))

    private static func dynamic(dark: (CGFloat, CGFloat, CGFloat),
                                light: (CGFloat, CGFloat, CGFloat)) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let rgb = isDark ? dark : light
            return NSColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
        }
    }
}

/// Метрики окна из макета docs/mockups/link-switch-windows.html.
enum RuleMetrics {
    static let windowSize = NSSize(width: 960, height: 620)
    static let minWindowSize = NSSize(width: 760, height: 520)
    static let contentInset = NSEdgeInsets(top: 18, left: 24, bottom: 14, right: 24)
    static let rowHeight: CGFloat = 52
    static let groupHeadHeight: CGFloat = 42
    static let cardGap: CGFloat = 10
    static let cardRadius: CGFloat = 9
    static let sideInset: CGFloat = 14
    static let columnGap: CGFloat = 12
    static let actionsWidth: CGFloat = 28
    static let controlHeight: CGFloat = 32
}

/// Колонки списка: сайт шире назначения, третья колонка под действие.
/// Схема одна для заголовка и для строк, поэтому они не разъезжаются при сужении.
enum RuleColumns {
    static let ratio: CGFloat = 1.2 / 0.9

    static func constrain(site: NSView, destination: NSView, actions: NSView?, in container: NSView) {
        NSLayoutConstraint.activate([
            site.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: RuleMetrics.sideInset),
            destination.leadingAnchor.constraint(equalTo: site.trailingAnchor, constant: RuleMetrics.columnGap),
            site.widthAnchor.constraint(equalTo: destination.widthAnchor, multiplier: ratio)
        ])
        if let actions {
            NSLayoutConstraint.activate([
                actions.leadingAnchor.constraint(equalTo: destination.trailingAnchor,
                                                 constant: RuleMetrics.columnGap),
                actions.trailingAnchor.constraint(equalTo: container.trailingAnchor,
                                                  constant: -RuleMetrics.sideInset),
                actions.widthAnchor.constraint(equalToConstant: RuleMetrics.actionsWidth)
            ])
        } else {
            NSLayoutConstraint.activate([
                destination.trailingAnchor.constraint(equalTo: container.trailingAnchor,
                                                      constant: -(RuleMetrics.sideInset
                                                                  + RuleMetrics.actionsWidth
                                                                  + RuleMetrics.columnGap))
            ])
        }
    }
}

/// Карточка с рамкой и скруглением. Цвета пересчитываются при смене темы.
class RuleCardView: NSView {
    var fillColor: NSColor = RulePalette.card {
        didSet { needsDisplay = true }
    }
    var borderColor: NSColor = .separatorColor {
        didSet { needsDisplay = true }
    }
    var cornerRadius: CGFloat = RuleMetrics.cardRadius {
        didSet { needsDisplay = true }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = fillColor.cgColor
        layer?.borderColor = borderColor.cgColor
        layer?.borderWidth = 1
        layer?.cornerRadius = cornerRadius
        layer?.masksToBounds = true
    }
}

/// Тонкая линия-разделитель.
final class RuleLineView: NSView {
    override var wantsUpdateLayer: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 1).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.separatorColor.cgColor
    }
}

/// Квадратная плитка с иконкой приложения или сайта.
final class RuleIconTile: NSView {
    private let imageView = NSImageView()

    init(size: CGFloat, radius: CGFloat) {
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        layer?.cornerRadius = radius
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imageView)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: size),
            heightAnchor.constraint(equalToConstant: size),
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            imageView.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var image: NSImage? {
        get { imageView.image }
        set { imageView.image = newValue }
    }

    var drawsFrame = false {
        didSet { needsDisplay = true }
    }

    var tintsImage = false {
        didSet { needsDisplay = true }
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = drawsFrame ? RulePalette.control.cgColor : NSColor.clear.cgColor
        layer?.borderWidth = drawsFrame ? 1 : 0
        layer?.borderColor = drawsFrame ? NSColor.separatorColor.cgColor : NSColor.clear.cgColor
        imageView.contentTintColor = tintsImage ? .secondaryLabelColor : nil
    }
}

enum RuleIcon {
    static func application(_ bundleID: String, size: CGFloat) -> NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        // Иконка из NSWorkspace общая: масштаб задаём копии, иначе портим её другим потребителям.
        guard let image = NSWorkspace.shared.icon(forFile: url.path).copy() as? NSImage else { return nil }
        image.size = NSSize(width: size, height: size)
        return image
    }

    static func symbol(_ name: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)
    }
}

/// Одна строка правила: сайт, назначение и действие.
final class RuleRowView: NSView {
    let rule: Rule
    var onSelect: ((Rule) -> Void)?
    var onEdit: ((Rule) -> Void)?
    var onDelete: ((Rule) -> Void)?

    private let siteIcon = RuleIconTile(size: 22, radius: 4)
    private let domainLabel = NSTextField(labelWithString: "")
    private let pathLabel = NSTextField(labelWithString: "")
    private let destIcon = RuleIconTile(size: 26, radius: 6)
    private let destLabel = NSTextField(labelWithString: "")
    private let moreButton = NSButton()
    private let separator = RuleLineView()
    private var isHovered = false
    private var tracking: NSTrackingArea?

    var isSelected = false {
        didSet {
            updateAppearance()
            setAccessibilitySelected(isSelected)
        }
    }

    var showsSeparator = true {
        didSet { separator.isHidden = !showsSeparator }
    }

    init(rule: Rule) {
        self.rule = rule
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: RuleMetrics.rowHeight).isActive = true

        domainLabel.font = .systemFont(ofSize: 13, weight: .medium)
        domainLabel.lineBreakMode = .byTruncatingTail
        domainLabel.stringValue = rule.host ?? L10n.text("Любой сайт")
        domainLabel.toolTip = domainLabel.stringValue

        pathLabel.font = .systemFont(ofSize: 11)
        pathLabel.textColor = .secondaryLabelColor
        pathLabel.lineBreakMode = .byTruncatingTail
        pathLabel.stringValue = rule.pathPattern.map { L10n.format("Путь: %@", $0) } ?? L10n.text("Любой путь")

        destLabel.font = .systemFont(ofSize: 13)
        destLabel.lineBreakMode = .byTruncatingTail
        destLabel.stringValue = BrowserCatalog.displayName(forBundleID: rule.destination.bundleID)
        destLabel.toolTip = destLabel.stringValue

        let labels = NSStackView(views: [domainLabel, pathLabel])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 1
        labels.translatesAutoresizingMaskIntoConstraints = false

        let site = NSView()
        site.translatesAutoresizingMaskIntoConstraints = false
        // Локальная заглушка вместо сетевого favicon: приложение не ходит
        // на сайты правил и не показывает случайные значки из кэша.
        let globe = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
        siteIcon.image = RuleIcon.symbol("globe")?.withSymbolConfiguration(globe)
        siteIcon.tintsImage = true
        siteIcon.setAccessibilityElement(false)
        site.addSubview(siteIcon)
        site.addSubview(labels)
        NSLayoutConstraint.activate([
            siteIcon.leadingAnchor.constraint(equalTo: site.leadingAnchor),
            siteIcon.centerYAnchor.constraint(equalTo: site.centerYAnchor),
            labels.leadingAnchor.constraint(equalTo: siteIcon.trailingAnchor, constant: 9),
            labels.trailingAnchor.constraint(lessThanOrEqualTo: site.trailingAnchor),
            labels.centerYAnchor.constraint(equalTo: site.centerYAnchor)
        ])

        destIcon.image = RuleIcon.application(rule.destination.bundleID, size: 26)
        destLabel.translatesAutoresizingMaskIntoConstraints = false
        let dest = NSView()
        dest.translatesAutoresizingMaskIntoConstraints = false
        dest.addSubview(destIcon)
        dest.addSubview(destLabel)
        NSLayoutConstraint.activate([
            destIcon.leadingAnchor.constraint(equalTo: dest.leadingAnchor),
            destIcon.centerYAnchor.constraint(equalTo: dest.centerYAnchor),
            destLabel.leadingAnchor.constraint(equalTo: destIcon.trailingAnchor, constant: 9),
            destLabel.trailingAnchor.constraint(lessThanOrEqualTo: dest.trailingAnchor),
            destLabel.centerYAnchor.constraint(equalTo: dest.centerYAnchor)
        ])

        moreButton.image = RuleIcon.symbol("ellipsis")
        moreButton.bezelStyle = .inline
        moreButton.isBordered = false
        moreButton.target = self
        moreButton.action = #selector(showMenu)
        moreButton.toolTip = L10n.text("Действия с правилом")
        moreButton.setAccessibilityLabel(L10n.text("Действия с правилом"))
        // Скрыта, пока строку не выбрали и не навели курсор. isHidden, а не alphaValue:
        // прозрачная кнопка остаётся кликабельной и ловит щелчки по пустому месту.
        moreButton.isHidden = true
        moreButton.translatesAutoresizingMaskIntoConstraints = false
        let actions = NSView()
        actions.translatesAutoresizingMaskIntoConstraints = false
        actions.addSubview(moreButton)
        NSLayoutConstraint.activate([
            moreButton.centerXAnchor.constraint(equalTo: actions.centerXAnchor),
            moreButton.centerYAnchor.constraint(equalTo: actions.centerYAnchor),
            moreButton.widthAnchor.constraint(equalToConstant: RuleMetrics.actionsWidth),
            moreButton.heightAnchor.constraint(equalToConstant: 24)
        ])

        addSubview(site)
        addSubview(dest)
        addSubview(actions)
        RuleColumns.constrain(site: site, destination: dest, actions: actions, in: self)
        for column in [site, dest, actions] {
            NSLayoutConstraint.activate([
                column.topAnchor.constraint(equalTo: topAnchor),
                column.bottomAnchor.constraint(equalTo: bottomAnchor)
            ])
        }

        addSubview(separator)
        NSLayoutConstraint.activate([
            separator.leadingAnchor.constraint(equalTo: leadingAnchor, constant: RuleMetrics.sideInset),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -RuleMetrics.sideInset),
            separator.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel([domainLabel.stringValue, pathLabel.stringValue, destLabel.stringValue]
            .joined(separator: ", "))
        setAccessibilityHelp(L10n.text("Открыть правило на изменение"))
        // Строка объявлена одним элементом, поэтому собственную кнопку «···»
        // надо либо отдать в дерево, либо убрать из него. Убираем: действия
        // доступны нажатием на строку и через список действий.
        moreButton.setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        let background: NSColor
        if isSelected {
            background = RulePalette.selection
        } else if isHovered {
            background = RulePalette.hover
        } else {
            background = .clear
        }
        layer?.backgroundColor = background.cgColor
        // isHidden, а не alphaValue: прозрачная кнопка оставалась кликабельной,
        // и щелчок по пустому месту в правом краю строки открывал меню.
        moreButton.isHidden = !(isSelected || isHovered)
    }

    private func updateAppearance() { needsDisplay = true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self,
                                  userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        onSelect?(rule)
        if event.clickCount == 2 { onEdit?(rule) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onSelect?(rule)
        return makeMenu()
    }

    @objc private func showMenu() {
        onSelect?(rule)
        makeMenu().popUp(positioning: nil,
                         at: NSPoint(x: 0, y: moreButton.bounds.minY),
                         in: moreButton)
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        let edit = menu.addItem(withTitle: L10n.text("Изменить правило"),
                                action: #selector(editRule),
                                keyEquivalent: "")
        edit.target = self
        edit.image = RuleIcon.symbol("pencil")
        let delete = menu.addItem(withTitle: L10n.text("Удалить правило"),
                                  action: #selector(deleteRule),
                                  keyEquivalent: "")
        delete.target = self
        delete.image = RuleIcon.symbol("trash")
        return menu
    }

    @objc private func editRule() { onEdit?(rule) }
    @objc private func deleteRule() { onDelete?(rule) }

    // MARK: - Доступность

    override func accessibilityPerformPress() -> Bool {
        onEdit?(rule)
        return true
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        let edit = NSAccessibilityCustomAction(name: L10n.text("Изменить правило")) { [weak self] in
            guard let self else { return false }
            self.onEdit?(self.rule)
            return true
        }
        let delete = NSAccessibilityCustomAction(name: L10n.text("Удалить правило")) { [weak self] in
            guard let self else { return false }
            self.onDelete?(self.rule)
            return true
        }
        return [edit, delete]
    }
}

/// Карточка группы: шапка с приложением, редактор и строки правил.
final class RuleGroupCard: RuleCardView {
    private let stack = NSStackView()

    init(title: String?,
         bundleID: String?,
         countText: String?,
         editor: NSView?,
         rows: [RuleRowView]) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        fillColor = RulePalette.card

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.distribution = .fill
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        if let title {
            addHeader(title: title, bundleID: bundleID, countText: countText)
        }
        if let editor {
            addFullWidth(editor)
            if !rows.isEmpty {
                addFullWidth(RuleLineView())
            }
        }
        for (index, row) in rows.enumerated() {
            row.showsSeparator = index < rows.count - 1
            addFullWidth(row)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var rows: [RuleRowView] {
        var result: [RuleRowView] = []
        collect(in: self, into: &result)
        return result
    }

    private func collect(in view: NSView, into result: inout [RuleRowView]) {
        for subview in view.subviews {
            if let row = subview as? RuleRowView {
                result.append(row)
            } else {
                collect(in: subview, into: &result)
            }
        }
    }

    private func addFullWidth(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    private func addHeader(title: String, bundleID: String?, countText: String?) {
        let head = RuleCardView(frame: .zero)
        head.fillColor = RulePalette.cardHead
        head.borderColor = .clear
        head.cornerRadius = 0

        let tile = RuleIconTile(size: 22, radius: 6)
        if let bundleID {
            tile.image = RuleIcon.application(bundleID, size: 22)
        } else {
            tile.isHidden = true
        }
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        let count = NSTextField(labelWithString: countText ?? "")
        count.font = .systemFont(ofSize: 11)
        count.textColor = .secondaryLabelColor
        count.alignment = .right

        let name = NSStackView(views: [tile, label])
        name.orientation = .horizontal
        name.alignment = .centerY
        name.spacing = 9

        let row = NSStackView(views: [name, NSView(), count])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        head.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: head.leadingAnchor, constant: RuleMetrics.sideInset),
            row.trailingAnchor.constraint(equalTo: head.trailingAnchor, constant: -RuleMetrics.sideInset),
            row.centerYAnchor.constraint(equalTo: head.centerYAnchor),
            head.heightAnchor.constraint(equalToConstant: RuleMetrics.groupHeadHeight)
        ])
        addFullWidth(head)
        addFullWidth(RuleLineView())
    }
}

/// Контейнер прокручиваемого содержимого: начало координат сверху.
final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}

/// Список правил: заголовок колонок, карточки групп, пустое состояние.
final class RuleListView: NSView {
    var onSortRequested: ((RuleListSort) -> Void)?
    var onSelect: ((Rule?) -> Void)?
    var onEdit: ((Rule) -> Void)?
    var onDelete: ((Rule) -> Void)?
    var onUndo: (() -> Void)?
    var onRedo: (() -> Void)?

    private let headView = NSView()
    private let siteSortButton = NSButton()
    private let destinationSortButton = NSButton()
    private let headLine = RuleLineView()
    private let scrollView = NSScrollView()
    private let documentView = FlippedDocumentView()
    private let documentStack = NSStackView()
    private var cards: [RuleGroupCard] = []
    private var selectedRuleID: UUID?
    private var sort: RuleListSort = .site
    private var ascending = true

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        headView.translatesAutoresizingMaskIntoConstraints = false
        headView.heightAnchor.constraint(equalToConstant: 26).isActive = true

        configure(siteSortButton, title: L10n.text("Сайт и путь"), action: #selector(sortBySite))
        configure(destinationSortButton, title: L10n.text("Открывать в"), action: #selector(sortByDestination))
        let actionsSpacer = NSView()
        actionsSpacer.translatesAutoresizingMaskIntoConstraints = false
        headView.addSubview(actionsSpacer)
        RuleColumns.constrain(site: siteSortButton,
                              destination: destinationSortButton,
                              actions: actionsSpacer,
                              in: headView)
        NSLayoutConstraint.activate([
            siteSortButton.topAnchor.constraint(equalTo: headView.topAnchor),
            destinationSortButton.topAnchor.constraint(equalTo: headView.topAnchor)
        ])

        headView.addSubview(headLine)
        NSLayoutConstraint.activate([
            headLine.leadingAnchor.constraint(equalTo: headView.leadingAnchor, constant: 2),
            headLine.trailingAnchor.constraint(equalTo: headView.trailingAnchor, constant: -2),
            headLine.bottomAnchor.constraint(equalTo: headView.bottomAnchor)
        ])

        documentStack.orientation = .vertical
        documentStack.alignment = .leading
        documentStack.distribution = .fill
        documentStack.spacing = RuleMetrics.cardGap
        documentStack.translatesAutoresizingMaskIntoConstraints = false

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        documentView.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(documentStack)
        scrollView.documentView = documentView

        addSubview(headView)
        addSubview(scrollView)
        NSLayoutConstraint.activate([
            headView.leadingAnchor.constraint(equalTo: leadingAnchor),
            headView.trailingAnchor.constraint(equalTo: trailingAnchor),
            headView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: headView.bottomAnchor, constant: 10),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            documentStack.leadingAnchor.constraint(equalTo: documentView.leadingAnchor),
            documentStack.trailingAnchor.constraint(equalTo: documentView.trailingAnchor),
            documentStack.topAnchor.constraint(equalTo: documentView.topAnchor),
            documentStack.bottomAnchor.constraint(equalTo: documentView.bottomAnchor),
            documentView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            documentView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor)
        ])
        updateSortTitles()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 51, 117: // Delete, Forward Delete
            if let rule = selectedRule { onDelete?(rule) }
        case 36, 76: // Return, Enter
            if let rule = selectedRule { onEdit?(rule) }
        case 126:
            moveSelection(.up)
        case 125:
            moveSelection(.down)
        case 116:
            moveSelection(.pageUp)
        case 121:
            moveSelection(.pageDown)
        case 115:
            moveSelection(.first)
        case 119:
            moveSelection(.last)
        default:
            super.keyDown(with: event)
        }
    }

    /// Пока фокус в списке, команды «Правка → Отменить» и «Повторить» приходят
    /// сюда. В текстовом поле их обрабатывает его собственный менеджер отмены.
    @objc func undo(_ sender: Any?) { onUndo?() }
    @objc func redo(_ sender: Any?) { onRedo?() }

    /// Строк, которые видны целиком, - для PageUp и PageDown.
    private var visibleRowCount: Int {
        max(1, Int(scrollView.contentView.bounds.height / RuleMetrics.rowHeight))
    }

    private func moveSelection(_ move: RuleListModel.SelectionMove) {
        let rows = allRows
        let current = selectedRuleID.flatMap { id in rows.firstIndex { $0.rule.id == id } }
        guard let index = RuleListModel.move(move, from: current, count: rows.count,
                                             pageSize: visibleRowCount),
              rows.indices.contains(index) else { return }
        let row = rows[index]
        selectedRuleID = row.rule.id
        applySelection()
        row.scrollToVisible(row.bounds)
        NSAccessibility.post(element: row, notification: .focusedUIElementChanged)
    }

    var selectedRule: Rule? {
        guard let selectedRuleID else { return nil }
        return allRows.first { $0.rule.id == selectedRuleID }?.rule
    }

    func setSort(_ sort: RuleListSort, ascending: Bool) {
        self.sort = sort
        self.ascending = ascending
        updateSortTitles()
    }

    func clearSelection() {
        selectedRuleID = nil
        applySelection()
    }

    func select(ruleID: UUID?) {
        selectedRuleID = ruleID
        applySelection()
    }

    private var allRows: [RuleRowView] {
        cards.flatMap(\.rows)
    }

    private func applySelection() {
        for row in allRows {
            row.isSelected = row.rule.id == selectedRuleID
        }
    }

    private func configure(_ button: NSButton, title: String, action: Selector) {
        button.title = title
        button.bezelStyle = .inline
        button.isBordered = false
        button.alignment = .left
        button.font = .systemFont(ofSize: 11, weight: .semibold)
        button.contentTintColor = .secondaryLabelColor
        button.target = self
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setAccessibilityLabel(L10n.format("Сортировать по %@", title))
        headView.addSubview(button)
    }

    private func updateSortTitles() {
        let arrow = ascending ? " ↑" : " ↓"
        siteSortButton.title = L10n.text("Сайт и путь") + (sort == .site ? arrow : "")
        destinationSortButton.title = L10n.text("Открывать в") + (sort == .destination ? arrow : "")
        siteSortButton.contentTintColor = sort == .site ? .labelColor : .secondaryLabelColor
        destinationSortButton.contentTintColor = sort == .destination ? .labelColor : .secondaryLabelColor
    }

    @objc private func sortBySite() { onSortRequested?(.site) }
    @objc private func sortByDestination() { onSortRequested?(.destination) }

    /// - Parameters:
    ///   - groups: сгруппированные правила в порядке отображения.
    ///   - editor: блок редактора, если пользователь добавляет или меняет правило.
    ///   - editorGroupKey: ключ группы, внутри которой показывать редактор; nil - отдельная карточка «Новое правило».
    ///   - empty: заглушка, если правил нет.
    func render(groups: [RuleGroup],
                editor: NSView? = nil,
                editorGroupKey: String? = nil,
                empty: NSView? = nil) {
        for view in documentStack.arrangedSubviews {
            documentStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        cards = []
        if ProcessInfo.processInfo.environment["LINK_SWITCH_DEBUG_LAYOUT"] != nil {
            NSLog("render: groups=%d editor=%@ key=%@", groups.count,
                  editor == nil ? "nil" : "set", editorGroupKey ?? "nil")
        }
        headView.isHidden = groups.isEmpty && editor == nil

        if let editor, editorGroupKey == nil {
            // Заголовок даёт сам редактор: второй такой же в шапке карточки не нужен.
            appendCard(RuleGroupCard(title: nil,
                                     bundleID: nil,
                                     countText: nil,
                                     editor: editor,
                                     rows: []))
        }

        for group in groups {
            let rows = group.rules.map { rule -> RuleRowView in
                let row = RuleRowView(rule: rule)
                row.isSelected = rule.id == selectedRuleID
                row.onSelect = { [weak self] rule in
                    guard let self else { return }
                    self.selectedRuleID = rule.id
                    self.window?.makeFirstResponder(self)
                    self.applySelection()
                    self.onSelect?(rule)
                }
                row.onEdit = { [weak self] rule in self?.onEdit?(rule) }
                row.onDelete = { [weak self] rule in self?.onDelete?(rule) }
                return row
            }
            let key = group.sourceBundleID ?? RuleListModel.anySourceKey
            let card = RuleGroupCard(title: group.title,
                                     bundleID: group.sourceBundleID,
                                     countText: "\(group.rules.count) " + RuleListModel.counter(group.rules.count,
                                                                                               singular: "Счётчик: правило",
                                                                                               few: "Счётчик: правила",
                                                                                               many: "Счётчик: правил"),
                                     editor: editorGroupKey == key ? editor : nil,
                                     rows: rows)
            appendCard(card)
        }

        if let empty, groups.isEmpty {
            let card = RuleCardView(frame: .zero)
            card.translatesAutoresizingMaskIntoConstraints = false
            empty.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(empty)
            NSLayoutConstraint.activate([
                empty.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 24),
                empty.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -24),
                empty.topAnchor.constraint(equalTo: card.topAnchor, constant: 32),
                empty.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -32)
            ])
            documentStack.addArrangedSubview(card)
            card.widthAnchor.constraint(equalTo: documentStack.widthAnchor).isActive = true
        }
        debugDumpLayout()
    }

    func debugDumpLayout() {
        guard ProcessInfo.processInfo.environment["LINK_SWITCH_DEBUG_LAYOUT"] != nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self else { return }
            NSLog("document=%@ stack=%@ clip=%@", NSStringFromRect(self.documentView.frame),
                  NSStringFromRect(self.documentStack.frame),
                  NSStringFromRect(self.scrollView.contentView.bounds))
            for case let card as RuleGroupCard in self.documentStack.arrangedSubviews {
                NSLog("card h=%.1f %@", card.frame.height, NSStringFromRect(card.frame))
                for row in card.rows {
                    NSLog("  row h=%.1f y=%.1f", row.frame.height, row.frame.origin.y)
                }
            }
        }
    }

    private func appendCard(_ card: RuleGroupCard) {
        documentStack.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: documentStack.widthAnchor).isActive = true
        cards.append(card)
    }
}
