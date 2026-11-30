import AppKit
import SwiftUI
import Combine

@MainActor
public final class MenuBarController: NSObject {
    private var statusItem: NSStatusItem?
    private var popupPanel: NSPanel?
    private var visualEffectView: NSVisualEffectView?
    private var hostingController: NSHostingController<MenuBarPopoverView>?
    private var outsideClickMonitor: Any?
    private var localClickMonitor: Any?
    private let manager: FanManager
    private var cancellables = Set<AnyCancellable>()
    private var lastRenderedStatusKey: String = ""

    // Pre-rasterized 2x Retina CGImage-backed 4-blade fan frames (24 frames over 90° blade symmetry = 3.75° step)
    private var fanFrames: [NSImage] = []
    private var currentDisplayedFrameIndex: Int = -1

    // Energy-efficient animation timer (created only while actively spinning; nil = 0 wakeups/sec)
    private var animationTimer: DispatchSourceTimer?
    private var currentTargetFPS: Int = 0
    private var lastTimestamp: CFTimeInterval = 0.0
    private var currentAngle: Double = 0.0
    private var angularVelocity: Double = 0.0
    private var targetAngularVelocity: Double = 0.0

    public var onOpenWindow: (() -> Void)?
    public var onOpenSettings: (() -> Void)?
    public var onOpenAbout: (() -> Void)?

    public init(manager: FanManager) {
        self.manager = manager
        super.init()
        fanFrames = MenuBarController.generateFanFrames(count: 24)
        setupStatusItem()
        setupPanel()
        startUpdating()
    }

    private static func generateFanFrames(count: Int = 24) -> [NSImage] {
        let logicalSize = NSSize(width: 16, height: 16)
        let scale = 2 // 32x32 px Retina bitmap (4 KB per frame)
        let pixelW = Int(logicalSize.width) * scale
        let pixelH = Int(logicalSize.height) * scale
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

        var frames: [NSImage] = []
        frames.reserveCapacity(count)
        let step = (0.5 * .pi) / CGFloat(count)

        for i in 0..<count {
            let angle = CGFloat(i) * step
            guard let ctx = CGContext(
                data: nil,
                width: pixelW,
                height: pixelH,
                bitsPerComponent: 8,
                bytesPerRow: pixelW * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ) else { continue }

            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)
            ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            ctx.translateBy(x: logicalSize.width / 2.0, y: logicalSize.height / 2.0)
            ctx.rotate(by: -angle) // clockwise rotation

            // Center hub
            ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: -2.0, y: -2.0, width: 4.0, height: 4.0))

            // 4 rounded aerodynamic blades
            for b in 0..<4 {
                ctx.saveGState()
                ctx.rotate(by: CGFloat(b) * (.pi / 2.0))
                let path = CGMutablePath()
                path.move(to: CGPoint(x: -1.2, y: 1.5))
                path.addQuadCurve(to: CGPoint(x: -2.2, y: 5.8), control: CGPoint(x: -2.8, y: 3.5))
                path.addArc(center: CGPoint(x: 0, y: 5.8), radius: 2.2, startAngle: .pi, endAngle: 0, clockwise: true)
                path.addQuadCurve(to: CGPoint(x: 1.2, y: 1.5), control: CGPoint(x: 2.8, y: 3.5))
                path.closeSubpath()
                ctx.addPath(path)
                ctx.fillPath()
                ctx.restoreGState()
            }

            if let cgImage = ctx.makeImage() {
                let frame = NSImage(cgImage: cgImage, size: logicalSize)
                frame.isTemplate = true
                frames.append(frame)
            }
        }
        return frames
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem?.button {
            button.action = #selector(statusBarButtonClicked(_:))
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageLeading
            if !fanFrames.isEmpty {
                currentDisplayedFrameIndex = 0
                button.image = fanFrames[0]
            }
        }
        updateStatusText()
        updateAnimationSpeed()
        syncAnimationTimer()
    }

    private func setupPanel() {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 340),
            styleMask: [.nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.level = .statusBar
        panel.isFloatingPanel = true
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let visualEffect = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 340, height: 340))
        visualEffect.material = .popover
        visualEffect.state = .inactive
        visualEffect.blendingMode = .behindWindow
        visualEffect.wantsLayer = true
        visualEffect.layer?.cornerRadius = 14
        visualEffect.layer?.masksToBounds = true
        visualEffect.layer?.borderWidth = 1.0
        visualEffect.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.25).cgColor
        panel.contentView = visualEffect
        self.visualEffectView = visualEffect

        NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.closePopover()
            }
        }

        self.popupPanel = panel
    }

    private func attachPopoverContentIfNeeded() {
        guard hostingController == nil, let visualEffect = visualEffectView else { return }
        let popoverView = MenuBarPopoverView(
            manager: manager,
            onOpenMainWindow: { [weak self] in
                self?.closePopover()
                self?.onOpenWindow?()
            },
            onOpenSettings: { [weak self] in
                self?.closePopover()
                self?.onOpenSettings?()
            },
            onOpenAbout: { [weak self] in
                self?.closePopover()
                self?.onOpenAbout?()
            },
            onQuit: {
                NSApplication.shared.terminate(nil)
            }
        )
        let hosting = NSHostingController(rootView: popoverView)
        hosting.view.frame = visualEffect.bounds
        hosting.view.autoresizingMask = [.width, .height]
        visualEffect.addSubview(hosting.view)
        self.hostingController = hosting
    }

    private func detachPopoverContent() {
        hostingController?.view.removeFromSuperview()
        hostingController = nil
    }

    private func startUpdating() {
        // Synchronize with FanManager telemetry, fan RPM, and overheat changes
        Publishers.Merge3(
            manager.$thermals.map { _ in () },
            manager.$fans.map { _ in () },
            manager.$isOverheating.map { _ in () }
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in
            guard let self = self else { return }
            self.updateAnimationSpeed()
            self.updateStatusText()
        }
        .store(in: &cancellables)

        Publishers.Merge3(
            manager.$menuBarLayoutStyle.map { _ in () },
            manager.$menuBarTempSource.map { _ in () },
            manager.$temperatureUnit.map { _ in () }
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in
            self?.lastRenderedStatusKey = ""
            self?.updateStatusText()
        }
        .store(in: &cancellables)

        Publishers.Merge3(
            manager.$menuBarAnimationMode.map { _ in () },
            manager.$isOnBattery.map { _ in () },
            manager.$isSuspendedForSleepOrLid.map { _ in () }
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in
            self?.syncAnimationTimer()
        }
        .store(in: &cancellables)

        Publishers.Merge3(
            manager.$activeMode.map { _ in () },
            manager.$isHelperConnected.map { _ in () },
            manager.$linkFans.map { _ in () }
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in
            self?.resizeVisiblePopoverIfNeeded()
        }
        .store(in: &cancellables)

        NotificationCenter.default.addObserver(
            forName: Notification.Name.NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncAnimationTimer()
            }
        }
    }

    private func effectiveAnimationFPS() -> Int {
        if manager.isSuspendedForSleepOrLid {
            return 0
        }
        if targetAngularVelocity <= 5.0 && angularVelocity <= 5.0 {
            return 0
        }
        return manager.menuBarAnimationMode.targetFPS(
            isOnBattery: manager.isOnBattery,
            isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled
        )
    }

    private func stopAnimationTimer() {
        animationTimer?.cancel()
        animationTimer = nil
        currentTargetFPS = 0
        lastTimestamp = 0.0
    }

    private func syncAnimationTimer() {
        let fps = effectiveAnimationFPS()
        if fps <= 0 {
            stopAnimationTimer()
            if angularVelocity > 0.0 || currentDisplayedFrameIndex != 0 {
                angularVelocity = 0.0
                currentAngle = 0.0
                if !fanFrames.isEmpty, currentDisplayedFrameIndex != 0 {
                    currentDisplayedFrameIndex = 0
                    statusItem?.button?.image = fanFrames[0]
                }
            }
            return
        }

        if animationTimer != nil && currentTargetFPS == fps {
            return
        }

        stopAnimationTimer()
        currentTargetFPS = fps
        let intervalMs = max(33, Int((1000.0 / Double(fps)).rounded()))
        let leewayMs = max(10, intervalMs / 4)
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: .milliseconds(intervalMs), leeway: .milliseconds(leewayMs))
        timer.setEventHandler { [weak self] in
            self?.animationTick()
        }
        self.animationTimer = timer
        timer.resume()
    }

    private func animationTick() {
        if manager.isSuspendedForSleepOrLid {
            syncAnimationTimer()
            return
        }
        guard let button = statusItem?.button else { return }

        let now = CACurrentMediaTime()
        if lastTimestamp == 0.0 {
            lastTimestamp = now
            return
        }

        let dt = min(0.15, max(0.01, now - lastTimestamp))
        lastTimestamp = now

        // Smoothly blend angular velocity towards target
        angularVelocity += (targetAngularVelocity - angularVelocity) * min(1.0, dt * 6.0)

        if angularVelocity <= 5.0 && targetAngularVelocity <= 5.0 {
            syncAnimationTimer()
            return
        }

        // Modulo 90.0° (one 4-blade symmetry period) mapped across 24 pre-rasterized Retina frames
        currentAngle = (currentAngle + angularVelocity * dt).truncatingRemainder(dividingBy: 90.0)
        guard !fanFrames.isEmpty else { return }
        let frameIndex = Int((currentAngle / 90.0) * Double(fanFrames.count)) % fanFrames.count

        if frameIndex != currentDisplayedFrameIndex {
            currentDisplayedFrameIndex = frameIndex
            button.image = fanFrames[frameIndex]
        }
    }

    private func updateAnimationSpeed() {
        if manager.isOverheating {
            targetAngularVelocity = 360.0
            syncAnimationTimer()
            return
        }

        let avgRpm = manager.fans.isEmpty ? 0 : (manager.fans.map(\.currentRPM).reduce(0, +) / Double(manager.fans.count))
        let avgPct = manager.fans.isEmpty ? 0 : (manager.fans.map(\.percentage).reduce(0, +) / Double(manager.fans.count))

        if avgRpm < 100 {
            targetAngularVelocity = 0.0
            syncAnimationTimer()
            return
        }

        let normalized = max(0.0, min(1.0, avgPct / 100.0))
        targetAngularVelocity = 100.0 + (normalized * 180.0)
        syncAnimationTimer()
    }

    private func updateStatusText() {
        guard let button = statusItem?.button else { return }

        let temp = manager.currentDisplayIntTemp
        let unitSym = manager.tempUnitSymbol
        let fans = manager.fans
        let layoutStyle = manager.menuBarLayoutStyle

        let leftRpm: Int
        let rightRpm: Int
        if fans.count >= 2 {
            leftRpm = fans[0].displayRPM
            rightRpm = fans[1].displayRPM
        } else if let first = fans.first {
            leftRpm = first.displayRPM
            rightRpm = first.displayRPM
        } else {
            leftRpm = 0
            rightRpm = 0
        }

        let fanCount = fans.count
        let shouldShowRPM: Bool
        if fanCount >= 2 {
            shouldShowRPM = (leftRpm > 0 || rightRpm > 0)
        } else if fanCount == 1 {
            shouldShowRPM = (leftRpm > 0)
        } else {
            shouldShowRPM = false
        }

        // Skip rebuilding NSAttributedString & forcing AppKit/WindowServer layout if nothing changed
        let statusKey = "\(layoutStyle.rawValue)|\(temp)|\(unitSym)|\(leftRpm)|\(rightRpm)|\(fanCount)|\(shouldShowRPM)"
        if statusKey == lastRenderedStatusKey {
            return
        }
        lastRenderedStatusKey = statusKey

        if layoutStyle == .iconOnly {
            button.title = ""
            button.imagePosition = .imageOnly
            return
        }
        button.imagePosition = .imageLeading

        if layoutStyle == .tempOnly {
            let font = NSFont.systemFont(ofSize: 13.0, weight: .regular)
            button.attributedTitle = NSAttributedString(
                string: "\(temp)\(unitSym)",
                attributes: [.font: font]
            )
            return
        }

        if layoutStyle == .rpmOnly {
            let font = NSFont.systemFont(ofSize: 12.0, weight: .regular)
            let avg = (leftRpm + rightRpm) / max(1, fanCount)
            let str = shouldShowRPM ? "\(avg) RPM" : "0 RPM"
            button.attributedTitle = NSAttributedString(string: str, attributes: [.font: font])
            return
        }

        guard shouldShowRPM else {
            // When RPM is 0, hide RPM completely and show only the temperature
            let font = NSFont.systemFont(ofSize: 13.0, weight: .regular)
            button.attributedTitle = NSAttributedString(
                string: "\(temp)\(unitSym)",
                attributes: [.font: font]
            )
            return
        }

        switch layoutStyle {
        case .stackedDual:
            if fanCount >= 2 {
                let pStyle = NSMutableParagraphStyle()
                pStyle.lineSpacing = 0.0
                pStyle.maximumLineHeight = 10.0
                pStyle.minimumLineHeight = 10.0

                let rpmAttrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .regular),
                    .paragraphStyle: pStyle
                ]
                let tempAttrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 12.0, weight: .regular),
                    .paragraphStyle: pStyle,
                    .baselineOffset: 1.0
                ]

                let str = NSMutableAttributedString()
                str.append(NSAttributedString(string: "\(leftRpm) rpm\n", attributes: rpmAttrs))
                str.append(NSAttributedString(string: "\(rightRpm) rpm   ", attributes: rpmAttrs))
                str.append(NSAttributedString(string: "\(temp)\(unitSym)", attributes: tempAttrs))
                button.attributedTitle = str
            } else {
                let font = NSFont.systemFont(ofSize: 12.0, weight: .regular)
                let str = "\(leftRpm) rpm   \(temp)\(unitSym)"
                button.attributedTitle = NSAttributedString(string: str, attributes: [.font: font])
            }

        case .singleLineAvg:
            let font = NSFont.systemFont(ofSize: 12.0, weight: .regular)
            let avg = (leftRpm + rightRpm) / max(1, fanCount)
            let str = "\(temp)\(unitSym) • \(avg) RPM"
            button.attributedTitle = NSAttributedString(string: str, attributes: [.font: font])

        case .singleLineDual:
            let font = NSFont.systemFont(ofSize: 12.0, weight: .regular)
            let str = "\(leftRpm) / \(rightRpm) RPM • \(temp)\(unitSym)"
            button.attributedTitle = NSAttributedString(string: str, attributes: [.font: font])

        case .tempOnly, .rpmOnly, .iconOnly:
            break
        }
    }

    @objc private func statusBarButtonClicked(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else { return }

        if event.type == .rightMouseUp {
            closePopover()
            showContextMenu(sender)
        } else {
            togglePopover(sender)
        }
    }

    private func togglePopover(_ sender: NSStatusBarButton) {
        if let panel = popupPanel, panel.isVisible {
            closePopover()
        } else {
            showPopover(sender)
        }
    }

    private func resizeVisiblePopoverIfNeeded() {
        guard let panel = popupPanel, panel.isVisible,
              let sender = statusItem?.button,
              let win = sender.window, let screen = win.screen else { return }

        let panelW: CGFloat = 340
        let idealSize = hostingController?.sizeThatFits(in: NSSize(width: panelW, height: 1000))
        let fittingH = idealSize?.height ?? hostingController?.view.fittingSize.height ?? 340
        let panelH: CGFloat = max(240, min(540, ceil(fittingH)))

        let buttonRectInWin = sender.convert(sender.bounds, to: nil)
        let buttonRectOnScreen = win.convertToScreen(buttonRectInWin)
        var x = buttonRectOnScreen.midX - panelW / 2
        x = max(screen.visibleFrame.minX + 8, min(x, screen.visibleFrame.maxX - panelW - 8))
        let y = buttonRectOnScreen.minY - panelH - 4

        panel.setFrame(NSRect(x: x, y: y, width: panelW, height: panelH), display: true, animate: true)
    }

    private func showPopover(_ sender: NSStatusBarButton) {
        guard let win = sender.window, let screen = win.screen else { return }

        if popupPanel == nil {
            setupPanel()
        }
        guard let panel = popupPanel else { return }
        visualEffectView?.state = .active
        attachPopoverContentIfNeeded()
        manager.setPopoverVisible(true)

        let buttonRectInWin = sender.convert(sender.bounds, to: nil)
        let buttonRectOnScreen = win.convertToScreen(buttonRectInWin)

        let panelW: CGFloat = 340
        let idealSize = hostingController?.sizeThatFits(in: NSSize(width: panelW, height: 1000))
        let fittingH = idealSize?.height ?? hostingController?.view.fittingSize.height ?? 340
        let panelH: CGFloat = max(240, min(540, ceil(fittingH)))

        var x = buttonRectOnScreen.midX - panelW / 2
        x = max(screen.visibleFrame.minX + 8, min(x, screen.visibleFrame.maxX - panelW - 8))
        let y = buttonRectOnScreen.minY - panelH - 4

        panel.setFrame(NSRect(x: x, y: y, width: panelW, height: panelH), display: true)
        panel.orderFront(nil)
        panel.makeKey()

        // Global mouse monitor: dismiss when clicking anywhere outside
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self = self, let sender = self.statusItem?.button, let win = sender.window else {
                self?.closePopover()
                return
            }
            let mouseLoc = NSEvent.mouseLocation
            let btnRect = win.convertToScreen(sender.convert(sender.bounds, to: nil))
            if !btnRect.contains(mouseLoc) {
                self.closePopover()
            }
        }

        // Local monitor: dismiss when clicking another window within the app
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            if let panel = self?.popupPanel, event.window != panel {
                self?.closePopover()
            }
            return event
        }
    }

    private func closePopover() {
        popupPanel?.orderOut(nil)
        visualEffectView?.state = .inactive
        detachPopoverContent()
        manager.setPopoverVisible(false)
        if let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideClickMonitor = nil
        }
        if let monitor = localClickMonitor {
            NSEvent.removeMonitor(monitor)
            localClickMonitor = nil
        }
    }

    private func showContextMenu(_ sender: NSStatusBarButton) {
        let menu = NSMenu()

        let avgTemp = manager.formatTemp(manager.thermals.cpuAvg)
        let peakTemp = manager.formatTemp(manager.thermals.cpuPeak)
        let gpuTemp = manager.formatTemp(manager.thermals.gpu)
        let fanDesc = manager.fans.map { "\($0.name): \(Int($0.currentRPM)) RPM" }.joined(separator: " | ")
        let header = NSMenuItem(title: "CPU Avg: \(avgTemp) (Peak: \(peakTemp)) • GPU: \(gpuTemp) • \(fanDesc)", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        menu.addItem(NSMenuItem.separator())

        // Layout style submenu
        let layoutMenu = NSMenu()
        for layout in MenuBarLayoutStyle.allCases {
            let item = NSMenuItem(title: layout.rawValue, action: #selector(didSelectLayoutStyle(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = layout
            item.state = (manager.menuBarLayoutStyle == layout) ? .on : .off
            layoutMenu.addItem(item)
        }
        let layoutSubItem = NSMenuItem(title: "Menu Bar Layout", action: nil, keyEquivalent: "")
        layoutSubItem.submenu = layoutMenu
        menu.addItem(layoutSubItem)

        // Fan icon animation submenu
        let animMenu = NSMenu()
        for animMode in MenuBarAnimationMode.allCases {
            let item = NSMenuItem(title: animMode.rawValue, action: #selector(didSelectAnimationMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = animMode
            item.state = (manager.menuBarAnimationMode == animMode) ? .on : .off
            animMenu.addItem(item)
        }
        let animSubItem = NSMenuItem(title: "Fan Icon Animation", action: nil, keyEquivalent: "")
        animSubItem.submenu = animMenu
        menu.addItem(animSubItem)

        // Temperature source submenu
        let tempMenu = NSMenu()
        for source in MenuBarTempSource.allCases {
            let item = NSMenuItem(title: source.rawValue, action: #selector(didSelectTempSource(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = source
            item.state = (manager.menuBarTempSource == source) ? .on : .off
            tempMenu.addItem(item)
        }
        let tempSubItem = NSMenuItem(title: "Temperature Metric", action: nil, keyEquivalent: "")
        tempSubItem.submenu = tempMenu
        menu.addItem(tempSubItem)

        menu.addItem(NSMenuItem.separator())

        for mode in FanMode.allCases {
            let item = NSMenuItem(title: mode.rawValue, action: #selector(didSelectMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode
            item.state = (manager.activeMode == mode) ? .on : .off
            menu.addItem(item)
        }

        menu.addItem(NSMenuItem.separator())

        // Background & Dock options
        let dockItem = NSMenuItem(title: "Hide Dock Icon", action: #selector(toggleDockIcon(_:)), keyEquivalent: "")
        dockItem.target = self
        dockItem.state = manager.runAsMenuBarOnly ? .on : .off
        menu.addItem(dockItem)

        let loginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin(_:)), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = manager.startAtLogin ? .on : .off
        menu.addItem(loginItem)

        let notifyItem = NSMenuItem(title: "Enable Thermal Alerts", action: #selector(toggleOverheatNotifications(_:)), keyEquivalent: "")
        notifyItem.target = self
        notifyItem.state = manager.enableOverheatNotifications ? .on : .off
        menu.addItem(notifyItem)

        menu.addItem(NSMenuItem.separator())

        let openItem = NSMenuItem(title: "Open Curve Editor...", action: #selector(openMainWindow), keyEquivalent: "o")
        openItem.target = self
        menu.addItem(openItem)

        let prefsItem = NSMenuItem(title: "Preferences...", action: #selector(openSettingsWindow), keyEquivalent: ",")
        prefsItem.target = self
        menu.addItem(prefsItem)

        let aboutItem = NSMenuItem(title: "About Fan Control...", action: #selector(openAboutWindow), keyEquivalent: "")
        aboutItem.target = self
        menu.addItem(aboutItem)

        let quitItem = NSMenuItem(title: "Quit", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
        statusItem?.button?.performClick(nil)
        statusItem?.menu = nil // Clear menu so subsequent left-clicks toggle popover
    }

    @objc private func toggleDockIcon(_ sender: NSMenuItem) {
        let newState = !manager.runAsMenuBarOnly
        manager.setRunAsMenuBarOnly(newState)
        sender.state = newState ? .on : .off
    }

    @objc private func toggleLaunchAtLogin(_ sender: NSMenuItem) {
        let newState = !manager.startAtLogin
        manager.setStartAtLogin(newState)
        sender.state = newState ? .on : .off
    }

    @objc private func toggleOverheatNotifications(_ sender: NSMenuItem) {
        let newState = !manager.enableOverheatNotifications
        manager.enableOverheatNotifications = newState
        manager.saveSettings()
        sender.state = newState ? .on : .off
    }

    @objc private func didSelectLayoutStyle(_ sender: NSMenuItem) {
        if let layout = sender.representedObject as? MenuBarLayoutStyle {
            manager.menuBarLayoutStyle = layout
            manager.saveSettings()
            updateStatusText()
        }
    }

    @objc private func didSelectAnimationMode(_ sender: NSMenuItem) {
        if let animMode = sender.representedObject as? MenuBarAnimationMode {
            manager.menuBarAnimationMode = animMode
            manager.saveSettings()
            syncAnimationTimer()
        }
    }

    @objc private func didSelectTempSource(_ sender: NSMenuItem) {
        if let source = sender.representedObject as? MenuBarTempSource {
            manager.menuBarTempSource = source
            UserDefaults.standard.set(true, forKey: "UserExplicitlySetMenuBarTempSource")
            manager.saveSettings()
            updateStatusText()
        }
    }

    @objc private func didSelectMode(_ sender: NSMenuItem) {
        if let mode = sender.representedObject as? FanMode {
            manager.setMode(mode)
        }
    }

    @objc private func openMainWindow() {
        closePopover()
        onOpenWindow?()
    }

    @objc private func openSettingsWindow() {
        closePopover()
        onOpenSettings?()
    }

    @objc private func openAboutWindow() {
        closePopover()
        onOpenAbout?()
    }

    public func shutdown() {
        closePopover()
        stopAnimationTimer()
    }

    @objc private func quitApp() {
        shutdown()
        NSApplication.shared.terminate(nil)
    }
}
