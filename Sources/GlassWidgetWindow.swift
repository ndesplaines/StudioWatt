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

/// Borderless, non-activating panel that lives on the desktop layer (below app windows,
/// above desktop icons), follows you across Spaces, and is draggable anywhere.
final class GlassWidgetWindow: NSPanel {
    static let desktopLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)

    /// - Parameters:
    ///   - autosaveName: key under which the user's chosen position is remembered.
    ///   - stackIndex: default slot (0 = top-right, 1 = below it, …) when no position is saved.
    init<Content: View>(rootView: Content, autosaveName: String, stackIndex: Int = 0) {
        let host = NSHostingView(rootView: rootView)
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

        let hasSavedFrame = UserDefaults.standard.string(forKey: "NSWindow Frame \(autosaveName)") != nil
        setFrameAutosaveName(autosaveName)
        if !hasSavedFrame, let screen = NSScreen.main {
            let v = screen.visibleFrame
            // Stack widgets down the right edge, 300 pt apart.
            let y = v.maxY - size.height - 28 - CGFloat(stackIndex) * 300
            setFrameOrigin(NSPoint(x: v.maxX - size.width - 28, y: max(y, v.minY + 28)))
        }
    }

    func applyFloating(_ floating: Bool) {
        level = floating ? .floating : Self.desktopLevel
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Any left-drag moves the widget (it has no left-click controls; right-click opens the menu).
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            performDrag(with: event)
            return
        }
        super.sendEvent(event)
    }
}
