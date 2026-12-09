import AppKit
import ApplicationServices

struct HotkeyBinding: Codable, Equatable {
    var keyCode: UInt16
    /// NSEvent.ModifierFlags / CGEventFlags raw value, not Carbon modifiers.
    var modifiers: UInt64
    static let fn = HotkeyBinding(keyCode: 63, modifiers: UInt64(NSEvent.ModifierFlags.function.rawValue))
    static let optionSpace = HotkeyBinding(keyCode: 49, modifiers: UInt64(NSEvent.ModifierFlags.option.rawValue))
}

struct HotkeyStateMachine {
    enum Action: Equatable { case hold(Bool), toggle }
    let hold: HotkeyBinding
    let toggle: HotkeyBinding
    private var held = false
    private var toggleDown = false
    private(set) var consumesLastEvent = false
    static let modifierMask = UInt64(NSEvent.ModifierFlags([.command, .option, .control, .shift, .function]).rawValue)

    mutating func consume(keyCode: UInt16, modifiers: UInt64, isDown: Bool, isRepeat: Bool) -> [Action] {
        let flags = modifiers & Self.modifierMask
        var result: [Action] = []
        let wasBound = (held && keyCode == hold.keyCode) || (toggleDown && keyCode == toggle.keyCode)
        // Release on physical key-up even if modifiers changed in the meantime.
        if keyCode == hold.keyCode {
            if !isDown, held { held = false; result.append(.hold(false)) }
            else if isDown, !held, !isRepeat, flags == hold.modifiers & Self.modifierMask {
                held = true; result.append(.hold(true))
            }
        }
        if keyCode == toggle.keyCode {
            if !isDown { toggleDown = false }
            else if !toggleDown, !isRepeat, flags == toggle.modifiers & Self.modifierMask {
                toggleDown = true; result.append(.toggle)
            }
        }
        consumesLastEvent = wasBound || !result.isEmpty
        return result
    }
    mutating func cancel() -> [Action] {
        defer { held = false; toggleDown = false }
        return held ? [.hold(false)] : []
    }
}

@MainActor final class GlobalHotkeyManager {
    enum Failure: LocalizedError {
        case identicalBindings, eventTapUnavailable
        var errorDescription: String? {
            switch self {
            case .identicalBindings: return "Hold and toggle shortcuts must differ."
            case .eventTapUnavailable: return "Global shortcuts require Input Monitoring or Accessibility access. Enable access in System Settings and retry."
            }
        }
    }
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var state: HotkeyStateMachine?
    private var holdCallback: ((Bool) -> Void)?
    private var toggleCallback: (() -> Void)?
    init() {}

    func install(hold: HotkeyBinding, toggle: HotkeyBinding, onHold: @escaping (Bool) -> Void, onToggle: @escaping () -> Void) throws {
        stop()
        guard hold != toggle else { throw Failure.identicalBindings }
        state = HotkeyStateMachine(hold: hold, toggle: toggle)
        holdCallback = onHold; toggleCallback = onToggle
        let mask = [CGEventType.keyDown, .keyUp, .flagsChanged].reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let manager = Unmanaged<GlobalHotkeyManager>.fromOpaque(context).takeUnretainedValue()
            // The source is attached only to the main run loop.
            let consumed = MainActor.assumeIsolated { manager.receive(type, event) }
            return consumed ? nil : Unmanaged.passUnretained(event)
        }
        guard let installed = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            state = nil; holdCallback = nil; toggleCallback = nil
            throw Failure.eventTapUnavailable
        }
        tap = installed
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, installed, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: installed, enable: true)
    }

    private func receive(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            deferDelivery(state?.cancel() ?? [])
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        let key = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        let down: Bool
        if type == .flagsChanged {
            let masks: [UInt16: CGEventFlags] = [63: .maskSecondaryFn, 56: .maskShift, 60: .maskShift, 59: .maskControl, 62: .maskControl, 58: .maskAlternate, 61: .maskAlternate, 55: .maskCommand, 54: .maskCommand]
            guard let mask = masks[key] else { return false }
            down = event.flags.contains(mask)
        } else { down = type == .keyDown }
        let actions = state?.consume(keyCode: key, modifiers: event.flags.rawValue, isDown: down, isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0) ?? []
        deferDelivery(actions)
        return state?.consumesLastEvent == true
    }
    // Cross-process AX and recorder work must not run in Quartz's tap callback.
    private func deferDelivery(_ actions: [HotkeyStateMachine.Action]) {
        guard !actions.isEmpty, let currentTap = tap else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.tap === currentTap else { return }
            self.deliver(actions)
        }
    }
    private func deliver(_ actions: [HotkeyStateMachine.Action]) {
        for action in actions {
            switch action { case .hold(let down): holdCallback?(down); case .toggle: toggleCallback?() }
        }
    }
    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil; source = nil
        let actions = state?.cancel() ?? []
        state = nil
        deliver(actions)
        holdCallback = nil; toggleCallback = nil
    }
    deinit {
        // Teardown never calls client closures from deinit.
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
    }
}
