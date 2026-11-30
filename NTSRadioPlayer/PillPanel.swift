import AppKit
import Observation
import ServiceManagement
import SwiftUI
import os

/// What the pill view needs from the window that hosts it.
@Observable
final class PillModel {
    var layout: PillLayout
    var isExpanded = false
    /// Pointer position in the panel, top-left origin; nil when outside.
    var pointer: CGPoint?

    init(layout: PillLayout) {
        self.layout = layout
    }
}

/// Borderless panel that floats above the menu bar on every Space and never
/// takes focus from the app you're working in.
final class PillPanel: NSPanel {
    init() {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        acceptsMouseMovedEvents = true
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    // Borderless windows may sit over the menu bar and the notch.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

/// Hosts the SwiftUI pill and reports the pointer with an always-active
/// tracking area, because the app is never frontmost.
final class PillHostingView: NSHostingView<PillView> {
    var onPointerChange: ((CGPoint?) -> Void)?
    var menuProvider: (() -> NSMenu)?
    private var pointerArea: NSTrackingArea?

    required init(rootView: PillView) {
        super.init(rootView: rootView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // The first click lands even while another app is frontmost.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pointerArea {
            removeTrackingArea(pointerArea)
        }

        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        pointerArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        guard event.trackingArea === pointerArea else { return }
        onPointerChange?(topLeftPoint(of: event))
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        onPointerChange?(topLeftPoint(of: event))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        guard event.trackingArea === pointerArea else { return }
        onPointerChange?(nil)
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let menu = menuProvider?() else {
            super.rightMouseDown(with: event)
            return
        }

        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    private func topLeftPoint(of event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        return isFlipped ? point : CGPoint(x: point.x, y: bounds.height - point.y)
    }
}

/// Owns the panel: keeps it pinned to the top of the main screen and opens
/// and closes the pill as the pointer comes and goes.
@MainActor
final class PillController: NSObject {
    private let logger = Logger(subsystem: AppConstants.logSubsystem, category: "PillController")
    private let player: RadioPlayerService
    private let model: PillModel
    private let artStore = ShowArtStore()
    private let panel = PillPanel()
    private let hostingView: PillHostingView
    private var isPointerInside = false
    /// Keeps the pill open regardless of the pointer (design work only).
    private var isPinnedOpen = false
    private var hoverTask: Task<Void, Never>?
    private var shrinkTask: Task<Void, Never>?
    private var screenObserver: NSObjectProtocol?

    private static let openDelay: Duration = .milliseconds(70)
    private static let closeDelay: Duration = .milliseconds(180)
    /// Long enough for the collapse spring to settle before the panel shrinks.
    private static let shrinkDelay: Duration = .milliseconds(420)

    init(player: RadioPlayerService) {
        self.player = player
        model = PillModel(layout: Self.currentLayout())
        hostingView = PillHostingView(rootView: PillView(player: player, model: model, artStore: artStore))
        super.init()

        hostingView.sizingOptions = []
        hostingView.onPointerChange = { [weak self] point in
            self?.pointerChanged(point)
        }
        hostingView.menuProvider = { [weak self] in
            self?.makeMenu() ?? NSMenu()
        }

        panel.contentView = hostingView
        panel.setFrame(model.layout.windowFrame(expanded: false), display: true)
        panel.orderFrontRegardless()

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.screensChanged()
            }
        }

        #if DEBUG
        // `-PillAlwaysExpanded YES` keeps the pill open for design work.
        if UserDefaults.standard.bool(forKey: "PillAlwaysExpanded") {
            isPinnedOpen = true
            expand()
        }
        #endif
    }

    private static func currentLayout() -> PillLayout {
        // The first screen is the one with the menu bar.
        guard let screen = NSScreen.screens.first else {
            return PillLayout(bandHeight: 24, gapWidth: 8, centerX: 0, topY: 0)
        }

        return PillLayout(screen: screen)
    }

    private func screensChanged() {
        model.layout = Self.currentLayout()
        panel.setFrame(model.layout.windowFrame(expanded: model.isExpanded), display: true)
        logger.log("screens changed band=\(self.model.layout.bandHeight) gap=\(self.model.layout.gapWidth)")
    }

    // MARK: Hover

    private func pointerChanged(_ point: CGPoint?) {
        model.pointer = point
        guard !isPinnedOpen else { return }

        let inside = point.map(isOverPill) ?? false
        guard inside != isPointerInside else { return }
        isPointerInside = inside
        logger.debug("pointer inside=\(inside)")

        hoverTask?.cancel()
        hoverTask = Task { [weak self] in
            try? await Task.sleep(for: inside ? Self.openDelay : Self.closeDelay)
            guard !Task.isCancelled, let self else { return }
            if inside {
                self.expand()
            } else {
                self.collapse()
            }
        }
    }

    /// Only the visible pill counts, not the shadow room around it.
    private func isOverPill(_ point: CGPoint) -> Bool {
        let size = model.layout.pillSize(expanded: model.isExpanded)
        let pill = CGRect(
            x: (hostingView.bounds.width - size.width) / 2,
            y: 0,
            width: size.width,
            height: size.height
        )
        return pill.insetBy(dx: -2, dy: -2).contains(point)
    }

    private func expand() {
        shrinkTask?.cancel()
        guard !model.isExpanded else { return }

        // Grow the panel first, in its own update, so the pill keeps its
        // place on screen; then animate the pill open on the next turn.
        panel.setFrame(model.layout.windowFrame(expanded: true), display: true)
        hostingView.layoutSubtreeIfNeeded()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard self.isPointerInside || self.isPinnedOpen else {
                // The pointer left before the pill opened; don't leave a
                // large transparent panel eating clicks.
                self.panel.setFrame(self.model.layout.windowFrame(expanded: false), display: true)
                return
            }
            self.model.isExpanded = true
            self.player.refreshNowPlaying()
        }
    }

    private func collapse() {
        guard model.isExpanded else { return }
        model.isExpanded = false

        shrinkTask?.cancel()
        shrinkTask = Task { [weak self] in
            try? await Task.sleep(for: Self.shrinkDelay)
            guard !Task.isCancelled, let self, !self.model.isExpanded else { return }
            self.panel.setFrame(self.model.layout.windowFrame(expanded: false), display: true)
        }
    }

    // MARK: Menu

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()

        let artStyle = NSMenuItem(title: "Art Style", action: nil, keyEquivalent: "")
        let styles = NSMenu()
        let current = ArtTreatment.current
        for treatment in ArtTreatment.allCases {
            let item = NSMenuItem(title: treatment.title, action: #selector(chooseArtStyle(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = treatment.rawValue
            item.state = treatment == current ? .on : .off
            styles.addItem(item)
        }
        artStyle.submenu = styles
        menu.addItem(artStyle)

        menu.addItem(.separator())

        let login = NSMenuItem(title: "Open at Login", action: #selector(toggleOpenAtLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Quit NTS Radio Player", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)

        return menu
    }

    @objc private func chooseArtStyle(_ sender: NSMenuItem) {
        guard let style = sender.representedObject as? String else { return }
        UserDefaults.standard.set(style, forKey: ArtTreatment.defaultsKey)
    }

    @objc private func toggleOpenAtLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled:
                try service.unregister()
            case .requiresApproval:
                SMAppService.openSystemSettingsLoginItems()
            default:
                try service.register()
            }
        } catch {
            logger.error("open at login failed error=\(error.localizedDescription, privacy: .public)")
        }
    }
}
