import AppKit

@MainActor
private func isCloseWindowShortcut(_ event: NSEvent) -> Bool {
    guard event.type == .keyDown,
          event.charactersIgnoringModifiers?.lowercased() == "w" else { return false }
    let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    return modifiers.contains(.command)
        && !modifiers.contains(.option)
        && !modifiers.contains(.control)
        && !modifiers.contains(.shift)
}

@MainActor
private func isFindShortcut(_ event: NSEvent) -> Bool {
    guard event.type == .keyDown,
          event.charactersIgnoringModifiers?.lowercased() == "f" else { return false }
    let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    return modifiers.contains(.command)
        && !modifiers.contains(.option)
        && !modifiers.contains(.control)
        && !modifiers.contains(.shift)
}

@MainActor
final class LinkShiftWindow: NSWindow {
    /// ⌘F ставит курсор в поиск. Пункта меню «Найти» нет, поэтому сочетание
    /// разбирается здесь же, как и ⌘W.
    var onFindShortcut: (() -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if isFindShortcut(event) {
            onFindShortcut?()
            return true
        }
        if isCloseWindowShortcut(event) {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor
final class LinkShiftPanel: NSPanel {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if isCloseWindowShortcut(event) {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
