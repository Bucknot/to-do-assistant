import AppKit

final class FloatingPanel: NSPanel {
    var onClose: (() -> Void)?

    static let panelWidth: CGFloat = 1100

    override init(
        contentRect: NSRect,
        styleMask style: NSWindow.StyleMask = [.titled, .closable, .fullSizeContentView, .nonactivatingPanel],
        backing bufferingType: NSWindow.BackingStoreType = .buffered,
        defer flag: Bool = false
    ) {
        super.init(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel, .resizable],
            backing: bufferingType,
            defer: flag
        )

        isFloatingPanel = true
        level = .floating
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        backgroundColor = .clear
        isOpaque = false
        alphaValue = 0.0

        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        let screenHeight = NSScreen.main?.visibleFrame.height ?? 900
        minSize = NSSize(width: Self.panelWidth, height: 400)
        maxSize = NSSize(width: Self.panelWidth, height: floor(screenHeight * 0.85))

        isReleasedWhenClosed = false
    }

    func positionNearTopCenter() {
        guard let screen = NSScreen.main else { return }
        let screenFrame = screen.visibleFrame
        let x = screenFrame.midX - frame.width / 2
        let y = screenFrame.maxY - frame.height - 40
        setFrameOrigin(NSPoint(x: x, y: y))
    }

    override func close() {
        onClose?()
    }

    override var canBecomeKey: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onClose?()
    }
}
