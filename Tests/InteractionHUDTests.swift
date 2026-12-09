import AppKit

@main struct InteractionHUDTests {
    @MainActor static func main() {
        _ = NSApplication.shared
        let hud = FloatingNotchHUD()
        assert(!hud.panel.canBecomeKey && !hud.panel.canBecomeMain)
        assert(hud.panel.styleMask.contains(.nonactivatingPanel))
        assert(hud.panel.ignoresMouseEvents)
        let activePID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        hud.show(.listening)
        assert(hud.panel.isVisible)
        assert(NSWorkspace.shared.frontmostApplication?.processIdentifier == activePID)
        hud.update(level: .nan); assert(hud.model.level == 0)
        hud.update(level: 2); assert(hud.model.level == 1)
        hud.update(level: -2); assert(hud.model.level == 0)
        for phase: HUDPhase in [.transcribing, .polishing, .done, .error("fixture")] { hud.show(phase) }
        hud.hide(); assert(!hud.panel.isVisible)
        let frame = FloatingNotchHUD.frame(in: NSRect(x: -1920, y: 0, width: 1920, height: 1080), topInset: 32)
        assert(frame.maxY == 1040 && frame.midX == -960)
        print("InteractionHUDTests: passed (nonactivating panel fixture)")
    }
}
