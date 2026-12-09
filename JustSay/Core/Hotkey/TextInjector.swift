import AppKit
import ApplicationServices
import Carbon.HIToolbox

struct InjectionIdentity {
    static func isSafeRole(_ role: String, subrole: String?) -> Bool {
        ["AXTextField", "AXTextArea", "AXComboBox"].contains(role) && subrole != "AXSecureTextField"
    }
    static func validSelection(_ range: CFRange, utf16Count: Int) -> Bool {
        range.location >= 0 && range.length >= 0 && range.location <= utf16Count && range.length <= utf16Count - range.location
    }
}

/// Materializes every advertised type of every item before touching the clipboard.
/// If a promised representation cannot be materialized, injection fails closed.
@MainActor struct ClipboardSnapshot {
    private let items: [[NSPasteboard.PasteboardType: Data]]
    private let capturedCount: Int
    init(_ board: NSPasteboard) throws {
        let initial = board.changeCount
        capturedCount = initial
        items = try (board.pasteboardItems ?? []).map { item in
            var payload: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                guard let data = item.data(forType: type) else { throw TextInjector.Failure.clipboardUnavailable }
                payload[type] = data
            }
            return payload
        }
        guard board.changeCount == initial else { throw TextInjector.Failure.clipboardUnavailable }
    }
    func writeTemporary(_ text: String, to board: NSPasteboard) throws -> Int {
        guard board.changeCount == capturedCount else { throw TextInjector.Failure.clipboardUnavailable }
        board.clearContents()
        let ownership = board.changeCount
        guard board.setString(text, forType: .string) else {
            try restore(to: board, ifOwned: ownership)
            throw TextInjector.Failure.clipboardUnavailable
        }
        return board.changeCount
    }
    @discardableResult func restore(to board: NSPasteboard, ifOwned count: Int) throws -> Bool {
        guard board.changeCount == count else { return false }
        let restored = items.map { payload -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in payload { item.setData(data, forType: type) }
            return item
        }
        board.clearContents()
        guard restored.isEmpty || board.writeObjects(restored) else { throw TextInjector.Failure.clipboardUnavailable }
        return true
    }
}

@MainActor final class TextInjector {
    struct Target {
        let bundleID: String
        fileprivate let pid: pid_t
        fileprivate let launchDate: Date
        fileprivate let application: AXUIElement
        fileprivate let window: AXUIElement
        fileprivate let element: AXUIElement
        fileprivate let selection: CFRange
        fileprivate let value: String
    }
    enum Failure: LocalizedError {
        case targetChanged, inaccessible, secureInput, clipboardUnavailable, eventUnavailable, busy, axWriteFailed, pasteUnverified
        var errorDescription: String? {
            switch self {
            case .targetChanged: return "The original app, window, field, or selection changed. Text was not sent."
            case .inaccessible: return "The focused text field is not accessible."
            case .secureInput: return "Dictation is disabled in secure text fields."
            case .clipboardUnavailable: return "The clipboard could not be safely preserved."
            case .eventUnavailable: return "A target-specific paste event could not be created."
            case .busy: return "Another insertion is in progress."
            case .axWriteFailed: return "The accessibility text insertion failed. No paste retry was attempted."
            case .pasteUnverified: return "Paste was sent, but the result could not be verified. Do not retry automatically."
            }
        }
    }
    private static var inserting = false
    private static func attribute(_ element: AXUIElement, _ key: CFString) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key, &result) == .success else { return nil }
        return result
    }
    private static func axElement(_ element: AXUIElement, _ key: CFString) -> AXUIElement? {
        guard let value = attribute(element, key), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
    private static func range(_ element: AXUIElement) -> CFRange? {
        guard let raw = attribute(element, kAXSelectedTextRangeAttribute as CFString), CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        let value = raw as! AXValue
        guard AXValueGetType(value) == .cfRange else { return nil }
        var range = CFRange()
        return AXValueGetValue(value, .cfRange, &range) ? range : nil
    }
    private static func safe(_ element: AXUIElement) -> Bool {
        guard !IsSecureEventInputEnabled(),
              let role = attribute(element, kAXRoleAttribute as CFString) as? String,
              InjectionIdentity.isSafeRole(role, subrole: attribute(element, kAXSubroleAttribute as CFString) as? String),
              (attribute(element, kAXEnabledAttribute as CFString) as? Bool) == true else { return false }
        var ancestor: AXUIElement? = element
        // Reject protected ancestors as well as the actual focused field.
        for _ in 0..<32 {
            guard let current = ancestor else { return true }
            if attribute(current, kAXSubroleAttribute as CFString) as? String == "AXSecureTextField" { return false }
            ancestor = axElement(current, kAXParentAttribute as CFString)
        }
        return false
    }
    static func capture() -> Target? {
        // Never prompts for or changes OS permissions.
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
              let app = NSWorkspace.shared.frontmostApplication,
              let bundleID = app.bundleIdentifier, let date = app.launchDate else { return nil }
        let application = AXUIElementCreateApplication(app.processIdentifier)
        guard let window = axElement(application, kAXFocusedWindowAttribute as CFString),
              let element = axElement(application, kAXFocusedUIElementAttribute as CFString), safe(element),
              let selected = range(element), let value = attribute(element, kAXValueAttribute as CFString) as? String,
              InjectionIdentity.validSelection(selected, utf16Count: value.utf16.count) else { return nil }
        return Target(bundleID: bundleID, pid: app.processIdentifier, launchDate: date, application: application, window: window, element: element, selection: selected, value: value)
    }
    private static func validate(_ target: Target) throws {
        guard !IsSecureEventInputEnabled() else { throw Failure.secureInput }
        guard let current = capture(), current.pid == target.pid, current.bundleID == target.bundleID,
              current.launchDate == target.launchDate, CFEqual(current.application, target.application),
              CFEqual(current.window, target.window), CFEqual(current.element, target.element),
              current.selection.location == target.selection.location, current.selection.length == target.selection.length,
              current.value == target.value else { throw Failure.targetChanged }
    }
    static func inject(_ text: String, into target: Target) async throws {
        guard !inserting else { throw Failure.busy }
        inserting = true
        defer { inserting = false }
        try Task.checkCancellation()
        try validate(target)
        guard !text.isEmpty else { return }
        var settable: DarwinBoolean = false
        let capability = AXUIElementIsAttributeSettable(target.element, kAXSelectedTextAttribute as CFString, &settable)
        if capability == .success && settable.boolValue {
            let result = AXUIElementSetAttributeValue(target.element, kAXSelectedTextAttribute as CFString, text as CFString)
            guard result == .success else { throw Failure.axWriteFailed }
            return
        }
        // Unknown AX errors could mean a stale/unsafe target; never paste in that case.
        guard capability == .success || capability == .attributeUnsupported || capability == .notImplemented else { throw Failure.inaccessible }
        guard let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: false) else { throw Failure.eventUnavailable }
        down.flags = .maskCommand; up.flags = .maskCommand
        let board = NSPasteboard.general
        let snapshot = try ClipboardSnapshot(board)
        try validate(target)
        try Task.checkCancellation()
        let written = try snapshot.writeTemporary(text, to: board)
        // No suspension between final identity check and PID-addressed events.
        do { try validate(target) } catch {
            try snapshot.restore(to: board, ifOwned: written)
            throw error
        }
        guard board.changeCount == written else { throw Failure.clipboardUnavailable }
        down.postToPid(target.pid); up.postToPid(target.pid)
        // Unstructured sleeper survives cancellation so clipboard text remains available
        // for the full delivery window, then restore only if we still own it.
        await Task.detached { try? await Task.sleep(nanoseconds: 150_000_000) }.value
        try snapshot.restore(to: board, ifOwned: written)
        let expected = (target.value as NSString).replacingCharacters(in: NSRange(location: target.selection.location, length: target.selection.length), with: text)
        guard let app = NSRunningApplication(processIdentifier: target.pid), app.launchDate == target.launchDate,
              attribute(target.element, kAXValueAttribute as CFString) as? String == expected else { throw Failure.pasteUnverified }
    }
}
