import AppKit
import Foundation

// MARK: - Click-Through Highlight Overlay Window

private final class HighlightView: NSView {
    var readingZoneGlobal: CGRect = .zero
    var activeNormRects: [[Double]] = []
    var liveDyNorm: CGFloat = 0
    var highlightOpacity: CGFloat = 0.15
    var visibilityAlpha: CGFloat = 1.0
    var showZoneBorder: Bool = false

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        bounds.fill()

        guard let win = window else { return }
        let winOrigin = win.frame.origin

        let localZone = readingZoneGlobal.offsetBy(dx: -winOrigin.x, dy: -winOrigin.y)

        if showZoneBorder && readingZoneGlobal.width > 10 && readingZoneGlobal.height > 10 {
            let borderPath = NSBezierPath(roundedRect: localZone, xRadius: 8, yRadius: 8)
            borderPath.lineWidth = 1.5
            let dash: [CGFloat] = [6, 5]
            borderPath.setLineDash(dash, count: 2, phase: 0)
            NSColor(srgbRed: 0.95, green: 0.72, blue: 0.12, alpha: 0.55).setStroke()
            borderPath.stroke()
        }

        guard !activeNormRects.isEmpty,
              readingZoneGlobal.width > 10,
              readingZoneGlobal.height > 10,
              visibilityAlpha > 0.01
        else { return }

        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.clip(to: localZone)

        // Whisper-light warm pastel yellow, inspired by Notability highlighter.
        let fillColor = NSColor(
            srgbRed: 1.0,
            green: 0.925,
            blue: 0.35,
            alpha: max(0.03, min(0.45, highlightOpacity)) * visibilityAlpha
        )
        fillColor.setFill()

        for norm in activeNormRects {
            let globalRect = ScreenCoords.normToAppKit(norm, in: readingZoneGlobal, dyNorm: liveDyNorm)
            guard globalRect.width > 1, globalRect.height > 1 else { continue }
            var localRect = globalRect.offsetBy(dx: -winOrigin.x, dy: -winOrigin.y)
            // Gentle padding tightly hugging characters without touching neighbors.
            localRect = localRect.insetBy(dx: -2.5, dy: -1.5)
            let path = NSBezierPath(roundedRect: localRect, xRadius: 3.5, yRadius: 3.5)
            path.fill()
        }

        ctx.restoreGState()
    }
}

final class HighlightOverlayWindow: NSWindow {
    private let highlightView = HighlightView()
    private var flashHideWork: DispatchWorkItem?

    init() {
        let screenFrame = NSScreen.screens.first?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        super.init(
            contentRect: screenFrame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        // Critical: prevents ScreenCaptureKit from capturing our own yellow tint!
        sharingType = .none
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isReleasedWhenClosed = false
        contentView = highlightView
    }

    func alignToScreen(for zone: CGRect) {
        let targetScreen = ScreenCoords.screen(for: zone)
        if frame != targetScreen.frame {
            setFrame(targetScreen.frame, display: true)
        }
        highlightView.readingZoneGlobal = zone
        highlightView.needsDisplay = true
    }

    func updateHighlight(
        zone: CGRect,
        rects: [[Double]],
        dyNorm: CGFloat,
        opacity: Double,
        isOffscreen: Bool
    ) {
        alignToScreen(for: zone)
        highlightView.activeNormRects = rects
        highlightView.liveDyNorm = dyNorm
        highlightView.highlightOpacity = CGFloat(opacity)
        highlightView.visibilityAlpha = isOffscreen ? 0.0 : 1.0
        highlightView.needsDisplay = true
        if !isVisible {
            orderFrontRegardless()
        }
    }

    func clearHighlight() {
        highlightView.activeNormRects = []
        highlightView.liveDyNorm = 0
        highlightView.needsDisplay = true
    }

    func updateOpacityOnly(_ opacity: Double) {
        highlightView.highlightOpacity = CGFloat(opacity)
        highlightView.needsDisplay = true
    }

    func flashZoneBorder(zone: CGRect, duration: TimeInterval = 1.2) {
        alignToScreen(for: zone)
        flashHideWork?.cancel()
        highlightView.showZoneBorder = true
        highlightView.needsDisplay = true
        orderFrontRegardless()

        let work = DispatchWorkItem { [weak self] in
            self?.highlightView.showZoneBorder = false
            self?.highlightView.needsDisplay = true
        }
        flashHideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }
}

// MARK: - Interactive Zone Selection & Resize Window

enum ZoneSelectionMode {
    case newSelection
    case adjustExisting(CGRect)
}

private enum DragHandle {
    case none
    case inside
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left
}

private final class ZoneSelectorView: NSView {
    var mode: ZoneSelectionMode = .newSelection
    var currentRect: CGRect?
    var onComplete: ((CGRect?) -> Void)?

    private var dragStart: CGPoint?
    private var initialRect: CGRect?
    private var activeHandle: DragHandle = .none

    private let handleSize: CGFloat = 12

    override var acceptsFirstResponder: Bool { true }

    override func resetCursorRects() {
        switch mode {
        case .newSelection:
            addCursorRect(bounds, cursor: .crosshair)
        case .adjustExisting:
            addCursorRect(bounds, cursor: .arrow)
            if let r = currentRect {
                addCursorRect(r.insetBy(dx: 8, dy: 8), cursor: .openHand)
            }
        }
    }

    private func handleRects(for r: CGRect) -> [(DragHandle, CGRect)] {
        let s = handleSize
        let hs = s * 0.5
        return [
            (.topLeft, CGRect(x: r.minX - hs, y: r.maxY - hs, width: s, height: s)),
            (.top, CGRect(x: r.midX - hs, y: r.maxY - hs, width: s, height: s)),
            (.topRight, CGRect(x: r.maxX - hs, y: r.maxY - hs, width: s, height: s)),
            (.right, CGRect(x: r.maxX - hs, y: r.midY - hs, width: s, height: s)),
            (.bottomRight, CGRect(x: r.maxX - hs, y: r.minY - hs, width: s, height: s)),
            (.bottom, CGRect(x: r.midX - hs, y: r.minY - hs, width: s, height: s)),
            (.bottomLeft, CGRect(x: r.minX - hs, y: r.minY - hs, width: s, height: s)),
            (.left, CGRect(x: r.minX - hs, y: r.midY - hs, width: s, height: s)),
        ]
    }

    private func hitTestHandle(_ pt: CGPoint, in r: CGRect) -> DragHandle {
        for (h, hr) in handleRects(for: r) {
            if hr.insetBy(dx: -8, dy: -8).contains(pt) {
                return h
            }
        }
        if r.contains(pt) {
            return .inside
        }
        return .none
    }

    override func draw(_ dirtyRect: NSRect) {
        // Subtle dim wash so user immediately knows selection mode is active.
        NSColor(white: 0.0, alpha: 0.09).setFill()
        bounds.fill()

        if let r = currentRect, r.width > 4, r.height > 4 {
            // Punch clear center tinted slightly warm yellow.
            NSColor(srgbRed: 1.0, green: 0.94, blue: 0.45, alpha: 0.12).setFill()
            let path = NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6)
            path.fill()

            path.lineWidth = 2.0
            NSColor(srgbRed: 0.96, green: 0.72, blue: 0.08, alpha: 0.92).setStroke()
            path.stroke()

            if case .adjustExisting = mode {
                for (_, hr) in handleRects(for: r) {
                    let hp = NSBezierPath(ovalIn: hr)
                    NSColor.white.setFill()
                    hp.fill()
                    NSColor(srgbRed: 0.92, green: 0.65, blue: 0.05, alpha: 1.0).setStroke()
                    hp.lineWidth = 1.8
                    hp.stroke()
                }
            }
        }

        // Floating hint pill centered near top of screen.
        let hintText: String
        switch mode {
        case .newSelection:
            hintText = "拖拽框定阅读区域，松手即刻开始连续跟读（按 ESC 取消）"
        case .adjustExisting:
            hintText = "拖动边框或四角微调阅读区，点击框外或按回车完成（按 ESC 取消）"
        }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13.5, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let size = (hintText as NSString).size(withAttributes: attrs)
        let pillW = size.width + 32
        let pillH: CGFloat = 34
        let pillRect = CGRect(
            x: (bounds.width - pillW) * 0.5,
            y: bounds.height - 96,
            width: pillW,
            height: pillH
        )
        NSColor(white: 0.10, alpha: 0.86).setFill()
        NSBezierPath(roundedRect: pillRect, xRadius: 17, yRadius: 17).fill()
        let textPt = CGPoint(x: pillRect.minX + 16, y: pillRect.minY + (pillH - size.height) * 0.5)
        (hintText as NSString).draw(at: textPt, withAttributes: attrs)
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        switch mode {
        case .newSelection:
            dragStart = pt
            currentRect = CGRect(origin: pt, size: .zero)
            needsDisplay = true
        case .adjustExisting:
            if let r = currentRect {
                let h = hitTestHandle(pt, in: r)
                if h == .none {
                    onComplete?(r)
                    return
                }
                activeHandle = h
                dragStart = pt
                initialRect = r
            }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        guard let start = dragStart else { return }

        switch mode {
        case .newSelection:
            let x = min(start.x, pt.x)
            let y = min(start.y, pt.y)
            let w = abs(pt.x - start.x)
            let h = abs(pt.y - start.y)
            currentRect = CGRect(x: x, y: y, width: w, height: h)
            needsDisplay = true

        case .adjustExisting:
            guard let orig = initialRect else { return }
            let dx = pt.x - start.x
            let dy = pt.y - start.y
            var minX = orig.minX
            var maxX = orig.maxX
            var minY = orig.minY
            var maxY = orig.maxY
            let minDim: CGFloat = 80

            switch activeHandle {
            case .inside:
                minX += dx; maxX += dx; minY += dy; maxY += dy
            case .left:
                minX = min(maxX - minDim, minX + dx)
            case .right:
                maxX = max(minX + minDim, maxX + dx)
            case .bottom:
                minY = min(maxY - minDim, minY + dy)
            case .top:
                maxY = max(minY + minDim, maxY + dy)
            case .topLeft:
                minX = min(maxX - minDim, minX + dx)
                maxY = max(minY + minDim, maxY + dy)
            case .topRight:
                maxX = max(minX + minDim, maxX + dx)
                maxY = max(minY + minDim, maxY + dy)
            case .bottomLeft:
                minX = min(maxX - minDim, minX + dx)
                minY = min(maxY - minDim, minY + dy)
            case .bottomRight:
                maxX = max(minX + minDim, maxX + dx)
                minY = min(maxY - minDim, minY + dy)
            case .none:
                break
            }
            currentRect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        switch mode {
        case .newSelection:
            if let r = currentRect, r.width >= 60, r.height >= 40 {
                onComplete?(r)
            } else {
                onComplete?(nil)
            }
        case .adjustExisting:
            activeHandle = .none
            dragStart = nil
            initialRect = nil
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // ESC
            onComplete?(nil)
        } else if event.keyCode == 36 || event.keyCode == 76 { // Return / Enter
            if case .adjustExisting = mode, let r = currentRect {
                onComplete?(r)
            }
        }
    }
}

final class ZoneSelectionOverlayWindow: NSPanel {
    private let selectorView = ZoneSelectorView()
    private var completionHandler: ((CGRect?) -> Void)?

    init() {
        let screenFrame = NSScreen.screens.first?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        super.init(
            contentRect: screenFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        sharingType = .none
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        contentView = selectorView
    }

    override var canBecomeKey: Bool { true }

    func beginSelection(mode: ZoneSelectionMode, onComplete: @escaping (CGRect?) -> Void) {
        let mousePt = NSEvent.mouseLocation
        let targetScreen: NSScreen
        if case .adjustExisting(let r) = mode {
            targetScreen = ScreenCoords.screen(for: r)
        } else {
            targetScreen = NSScreen.screens.first(where: { $0.frame.contains(mousePt) }) ?? NSScreen.screens.first!
        }

        setFrame(targetScreen.frame, display: true)
        selectorView.mode = mode
        switch mode {
        case .newSelection:
            selectorView.currentRect = nil
        case .adjustExisting(let globalRect):
            selectorView.currentRect = globalRect.offsetBy(dx: -targetScreen.frame.minX, dy: -targetScreen.frame.minY)
        }

        self.completionHandler = onComplete
        selectorView.onComplete = { [weak self] localRect in
            guard let self else { return }
            let screenOrigin = self.frame.origin
            self.orderOut(nil)
            let handler = self.completionHandler
            self.completionHandler = nil
            if let localRect {
                handler?(localRect.offsetBy(dx: screenOrigin.x, dy: screenOrigin.y))
            } else {
                handler?(nil)
            }
        }

        selectorView.needsDisplay = true
        invalidateCursorRects(for: selectorView)
        makeKeyAndOrderFront(nil)
        makeFirstResponder(selectorView)
    }

    func finishCurrentAdjustment() -> CGRect? {
        guard isVisible else { return nil }
        let localRect = selectorView.currentRect
        let origin = frame.origin
        orderOut(nil)
        completionHandler = nil
        return localRect?.offsetBy(dx: origin.x, dy: origin.y)
    }
}

// MARK: - Subtle Click-Through Macaron Toast HUD

enum SpeedToastStyle {
    case taro
    case mint
    case sakura
}

private final class SpeedToastView: NSView {
    var message: String = ""
    var style: SpeedToastStyle = .taro

    override func draw(_ dirtyRect: NSRect) {
        let bgColor: NSColor
        let fgColor: NSColor
        switch style {
        case .taro:
            bgColor = NSColor(srgbRed: 0.886, green: 0.847, blue: 0.988, alpha: 0.96)
            fgColor = NSColor(srgbRed: 0.271, green: 0.180, blue: 0.471, alpha: 1.0)
        case .mint:
            bgColor = NSColor(srgbRed: 0.824, green: 0.957, blue: 0.902, alpha: 0.96)
            fgColor = NSColor(srgbRed: 0.106, green: 0.341, blue: 0.263, alpha: 1.0)
        case .sakura:
            bgColor = NSColor(srgbRed: 0.988, green: 0.835, blue: 0.875, alpha: 0.96)
            fgColor = NSColor(srgbRed: 0.412, green: 0.141, blue: 0.220, alpha: 1.0)
        }

        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: bounds.height * 0.5, yRadius: bounds.height * 0.5)
        bgColor.setFill()
        path.fill()
        NSColor(white: 1.0, alpha: 0.65).setStroke()
        path.lineWidth = 1.0
        path.stroke()

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold),
            .foregroundColor: fgColor,
        ]
        let size = (message as NSString).size(withAttributes: attrs)
        let pt = CGPoint(x: (bounds.width - size.width) * 0.5, y: (bounds.height - size.height) * 0.5)
        (message as NSString).draw(at: pt, withAttributes: attrs)
    }
}

final class SpeedToastWindow: NSPanel {
    private let toastView = SpeedToastView()
    private var hideWork: DispatchWorkItem?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 112, height: 32),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        ignoresMouseEvents = true
        sharingType = .none
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isReleasedWhenClosed = false
        contentView = toastView
    }

    func show(message: String, style: SpeedToastStyle = .taro, duration: TimeInterval = 0.75) {
        let mousePt = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mousePt) }) ?? NSScreen.screens.first!
        let menuBarH = max(screen.frame.maxY - screen.visibleFrame.maxY, screen.safeAreaInsets.top, 26)
        let w: CGFloat = max(108, CGFloat(message.count) * 14 + 28)
        let h: CGFloat = 32
        let x = screen.frame.maxX - w - 18
        let y = screen.frame.maxY - menuBarH - h - 14

        setFrame(NSRect(x: x, y: y, width: w, height: h), display: true)
        toastView.message = message
        toastView.style = style
        toastView.needsDisplay = true

        hideWork?.cancel()
        alphaValue = 1.0
        orderFrontRegardless()

        let work = DispatchWorkItem { [weak self] in
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.20
                self?.animator().alphaValue = 0.0
            }, completionHandler: {
                if self?.alphaValue == 0.0 {
                    self?.orderOut(nil)
                }
            })
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }
}
