import AppKit
import SwiftUI

/// Builds the widget's backing surface.
/// macOS 26+ ships `NSGlassEffectView` (Liquid Glass). The local Command Line Tools SDK (15.4)
/// predates that header, so the class is resolved at runtime and configured via KVC.
/// Older systems fall back to a behind-window vibrancy material.
enum GlassSurface {
    static var isLiquidGlass: Bool { NSClassFromString("NSGlassEffectView") != nil }

    static func make(wrapping content: NSView, cornerRadius: CGFloat) -> NSView {
        if let glassType = NSClassFromString("NSGlassEffectView") as? NSView.Type {
            let glass = glassType.init(frame: content.frame)
            glass.setValue(cornerRadius, forKey: "cornerRadius")
            glass.setValue(content, forKey: "contentView")
            return glass
        }
        let fx = NSVisualEffectView(frame: content.frame)
        fx.material = .hudWindow
        fx.blendingMode = .behindWindow
        fx.state = .active
        fx.wantsLayer = true
        fx.layer?.cornerRadius = cornerRadius
        fx.layer?.cornerCurve = .continuous
        fx.layer?.masksToBounds = true
        content.frame = fx.bounds
        content.autoresizingMask = [.width, .height]
        fx.addSubview(content)
        return fx
    }
}

/// Moves a window by following the pointer in screen coordinates (immune to the window moving underneath).
final class WindowMover {
    weak var window: NSWindow?
    private var start: (mouse: NSPoint, origin: NSPoint)?

    func drag() {
        guard let w = window else { return }
        let mouse = NSEvent.mouseLocation
        if start == nil { start = (mouse, w.frame.origin) }
        guard let s = start else { return }
        w.setFrameOrigin(NSPoint(x: s.origin.x + mouse.x - s.mouse.x, y: s.origin.y + mouse.y - s.mouse.y))
    }

    func end() { start = nil }
}

/// Lets the widget background be dragged while buttons, toggles and pickers keep working.
private struct DraggableRoot<Content: View>: View {
    let mover: WindowMover
    let content: Content

    var body: some View {
        content
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { _ in mover.drag() }
                .onEnded { _ in mover.end() })
    }
}

/// Delivers the first click to controls even when StudioWatt isn't the active app.
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Borderless, non-activating panel that lives on the desktop layer (below app windows,
/// above desktop icons), follows you across Spaces, and is draggable by its background.
final class GlassWidgetWindow: NSPanel {
    static let desktopLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)

    /// True when no user-chosen position was saved before this launch (AppDelegate then stacks it).
    let isNewlyPlaced: Bool
    private let mover: WindowMover

    /// - Parameter autosaveName: key under which the user's chosen position is remembered.
    init<Content: View>(rootView: Content, autosaveName: String) {
        isNewlyPlaced = UserDefaults.standard.string(forKey: "NSWindow Frame \(autosaveName)") == nil
        let mover = WindowMover()
        self.mover = mover
        let host = FirstMouseHostingView(rootView: DraggableRoot(mover: mover, content: rootView))
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)

        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)

        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        contentView = GlassSurface.make(wrapping: host, cornerRadius: 26)
        setContentSize(size)

        setFrameAutosaveName(autosaveName)
        // A restored frame carries the old size; keep the saved top-left but use the current content size.
        if frame.size != size {
            setFrame(NSRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height), display: false)
        }
        mover.window = self
    }

    /// Stacks widgets top-to-bottom in a right-aligned column on `screen`, wrapping to a new column
    /// on the left only when the screen is too short. Positions are autosaved.
    static func arrangeInColumn(_ windows: [GlassWidgetWindow], on screen: NSScreen?, margin: CGFloat = 28, gap: CGFloat = 16) {
        guard let v = (screen ?? NSScreen.main)?.visibleFrame, !windows.isEmpty else { return }
        let columnWidth = windows.map(\.frame.width).max() ?? 360
        var right = v.maxX - margin
        var top = v.maxY - margin
        for w in windows {
            let size = w.frame.size
            if top - size.height < v.minY + margin, top < v.maxY - margin {   // column full → wrap left
                right -= columnWidth + gap
                top = v.maxY - margin
            }
            w.setFrameOrigin(NSPoint(x: right - size.width, y: top - size.height))
            top -= size.height + gap
        }
    }

    func applyFloating(_ floating: Bool) {
        level = floating ? .floating : Self.desktopLevel
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
