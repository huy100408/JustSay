import AppKit

@main struct InteractionHotkeyTests {
    @MainActor static func main() throws {
        var engine = HotkeyStateMachine(hold: .fn, toggle: .optionSpace)
        assert(engine.consume(keyCode: 63, modifiers: HotkeyBinding.fn.modifiers, isDown: true, isRepeat: false) == [.hold(true)])
        assert(engine.consume(keyCode: 63, modifiers: HotkeyBinding.fn.modifiers, isDown: true, isRepeat: false).isEmpty)
        assert(engine.consume(keyCode: 63, modifiers: 0, isDown: false, isRepeat: false) == [.hold(false)])
        assert(engine.consume(keyCode: 49, modifiers: HotkeyBinding.optionSpace.modifiers, isDown: true, isRepeat: false) == [.toggle])
        assert(engine.consumesLastEvent, "The bound key must not modify the target editor")
        assert(engine.consume(keyCode: 49, modifiers: HotkeyBinding.optionSpace.modifiers, isDown: true, isRepeat: true).isEmpty)
        assert(engine.consumesLastEvent, "Autorepeat must also be suppressed")
        _ = engine.consume(keyCode: 49, modifiers: 0, isDown: false, isRepeat: false)
        assert(engine.consumesLastEvent, "Companion key-up must also be suppressed")
        assert(engine.consume(keyCode: 49, modifiers: HotkeyBinding.optionSpace.modifiers | UInt64(NSEvent.ModifierFlags.shift.rawValue), isDown: true, isRepeat: false).isEmpty)
        assert(!engine.consumesLastEvent, "Unbound combinations pass through")
        var custom = HotkeyStateMachine(hold: .init(keyCode: 0, modifiers: UInt64(NSEvent.ModifierFlags.control.rawValue)), toggle: .optionSpace)
        assert(custom.consume(keyCode: 0, modifiers: UInt64(NSEvent.ModifierFlags.control.rawValue), isDown: true, isRepeat: false) == [.hold(true)])
        assert(custom.consume(keyCode: 0, modifiers: 0, isDown: false, isRepeat: false) == [.hold(false)])
        let data = try JSONEncoder().encode(HotkeyBinding.fn)
        let decoded = try JSONDecoder().decode(HotkeyBinding.self, from: data)
        assert(decoded == .fn)
        let manager = GlobalHotkeyManager()
        do {
            try manager.install(hold: .fn, toggle: .fn, onHold: { _ in }, onToggle: {})
            assertionFailure("Identical bindings must fail before creating an event tap")
        } catch GlobalHotkeyManager.Failure.identicalBindings {}
        manager.stop(); manager.stop()
        var cancellable = HotkeyStateMachine(hold: .fn, toggle: .optionSpace)
        _ = cancellable.consume(keyCode: 63, modifiers: HotkeyBinding.fn.modifiers, isDown: true, isRepeat: false)
        assert(cancellable.cancel() == [.hold(false)])
        assert(cancellable.cancel().isEmpty)
        print("InteractionHotkeyTests: passed")
    }
}
