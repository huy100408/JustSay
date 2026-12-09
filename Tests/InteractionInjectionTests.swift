import AppKit

@main struct InteractionInjectionTests {
    @MainActor static func main() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let first = NSPasteboardItem()
        first.setString("original", forType: .string)
        first.setData(Data([0, 1, 255]), forType: NSPasteboard.PasteboardType("org.justsay.fixture"))
        let second = NSPasteboardItem()
        second.setString("second", forType: .string)
        board.clearContents(); assert(board.writeObjects([first, second]))
        let snapshot = try ClipboardSnapshot(board)
        let ownership = try snapshot.writeTemporary("dictated", to: board)
        assert(board.string(forType: .string) == "dictated")
        let restored = try snapshot.restore(to: board, ifOwned: ownership)
        assert(restored)
        assert(board.pasteboardItems?.count == 2)
        assert(board.pasteboardItems?[0].data(forType: .init("org.justsay.fixture")) == Data([0, 1, 255]))
        assert(board.pasteboardItems?[1].string(forType: .string) == "second")
        board.clearContents(); board.setString("new user copy", forType: .string)
        let stale = ownership
        let refused = try snapshot.restore(to: board, ifOwned: stale)
        assert(!refused)
        assert(board.string(forType: .string) == "new user copy")
        do {
            _ = try snapshot.writeTemporary("must not replace new copy", to: board)
            assertionFailure("A stale snapshot must never replace a newer clipboard")
        } catch TextInjector.Failure.clipboardUnavailable {}
        assert(board.string(forType: .string) == "new user copy")
        assert(InjectionIdentity.isSafeRole("AXTextField", subrole: nil))
        assert(!InjectionIdentity.isSafeRole("AXTextField", subrole: "AXSecureTextField"))
        assert(!InjectionIdentity.isSafeRole("AXButton", subrole: nil))
        assert(InjectionIdentity.validSelection(CFRange(location: 1, length: 2), utf16Count: 3))
        assert(!InjectionIdentity.validSelection(CFRange(location: -1, length: 0), utf16Count: 3))
        assert(!InjectionIdentity.validSelection(CFRange(location: Int.max, length: 2), utf16Count: 3))
        print("InteractionInjectionTests: passed (private pasteboard only)")
    }
}
