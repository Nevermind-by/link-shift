import AppKit

/// Короткое всплывающее подтверждение внизу экрана: что именно запомнилось.
@MainActor
enum Toast {
    private static var window: NSPanel?

    static func show(_ text: String, detail: String? = nil) {
        window?.orderOut(nil)
        window = nil

        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 64),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered,
                            defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 14
        effect.layer?.cornerCurve = .continuous
        effect.translatesAutoresizingMaskIntoConstraints = false

        let title = NSTextField(labelWithString: text)
        title.font = .systemFont(ofSize: 12, weight: .medium)
        title.textColor = .labelColor
        title.alignment = .center
        title.lineBreakMode = .byTruncatingMiddle
        title.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.spacing = 2
        stack.alignment = .centerX
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(title)
        if let detail {
            let sub = NSTextField(labelWithString: detail)
            sub.font = .systemFont(ofSize: 10)
            sub.textColor = .secondaryLabelColor
            sub.alignment = .center
            sub.lineBreakMode = .byTruncatingMiddle
            stack.addArrangedSubview(sub)
        }

        panel.contentView = effect
        effect.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -16),
            stack.centerYAnchor.constraint(equalTo: effect.centerYAnchor)
        ])

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if let screen {
            let frame = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: frame.midX - 190, y: frame.minY + 80))
        }
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        window = panel

        // Тост исчезает сам и ничего не фокусирует, поэтому без отдельного запроса
        // VoiceOver не узнаёт о подтверждении или ошибке.
        AccessibilityAnnouncer.announce([text, detail].compactMap { $0 }.joined(separator: ". "))

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            panel.animator().alphaValue = 1
        }
        // Задержка и затухание через Task на главном акторе: замыкание DispatchQueue
        // не изолировано и обращаться к static-свойству из него нельзя.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            await NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                panel.animator().alphaValue = 0
            }
            try? await Task.sleep(nanoseconds: 300_000_000)
            panel.orderOut(nil)
            if window === panel { window = nil }
        }
    }
}
