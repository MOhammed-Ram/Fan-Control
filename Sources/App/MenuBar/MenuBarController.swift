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
    private var fanCGImages: [CGImage] = []
    private var currentDisplayedFrameIndex: Int = 0
    private var lastAvgFanPct: Double = 0.0
    private var lastLeftFanPct: Double = 0.0
    private var lastRightFanPct: Double = 0.0
    private var lastFanCountForIndicator: Int = 2
    private var lastTempTextForIndicator: String = "45°C"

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
        let generated = MenuBarController.generateFanFrames(count: 24)
        fanFrames = generated.images
        fanCGImages = generated.cgImages
        setupStatusItem()
        setupPanel()
        startUpdating()
    }

    private static func generateFanFrames(count: Int = 24) -> (images: [NSImage], cgImages: [CGImage]) {
        let logicalSize = NSSize(width: 16, height: 16)
        let scale = 2 // 32x32 px Retina bitmap (4 KB per frame)
        let pixelW = Int(logicalSize.width) * scale
        let pixelH = Int(logicalSize.height) * scale
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

        var frames: [NSImage] = []
        var cgImages: [CGImage] = []
        frames.reserveCapacity(count)
        cgImages.reserveCapacity(count)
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
                cgImages.append(cgImage)
            }
        }
        return (frames, cgImages)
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
            self?.syncAnimationTimer()
        }
        .store(in: &cancellables)

        Publishers.Merge3(
            manager.$menuBarAnimationMode.map { _ in () },
            manager.$isOnBattery.map { _ in () },
            manager.$isSuspendedForSleepOrLid.map { _ in () }
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in
            self?.updateAnimationSpeed()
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
        if !manager.menuBarLayoutStyle.usesAnimatedFanIcon {
            return 0
        }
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
                currentDisplayedFrameIndex = 0
                applyStatusImage(frameIndex: 0)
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
        if manager.isSuspendedForSleepOrLid || !manager.menuBarLayoutStyle.usesAnimatedFanIcon {
            syncAnimationTimer()
            return
        }
        guard statusItem?.button != nil else { return }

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
            applyStatusImage(frameIndex: frameIndex)
        }
    }

    // MARK: - Compact Indicator & Icon Template Rendering

    private func applyStatusImage(frameIndex: Int) {
        guard let button = statusItem?.button, !fanFrames.isEmpty, !fanCGImages.isEmpty else { return }
        let safeIdx = max(0, min(fanFrames.count - 1, frameIndex))
        let style = manager.menuBarLayoutStyle

        switch style {
        case .speedRingTemp:
            button.image = renderSpeedRingImage(pct: lastAvgFanPct, fanCG: fanCGImages[safeIdx])
        case .speedArcTemp:
            button.image = renderSpeedArcImage(pct: lastAvgFanPct, fanCG: fanCGImages[safeIdx])
        case .dualBarsTemp:
            button.image = renderDualBarsImage(leftPct: lastLeftFanPct, rightPct: lastRightFanPct, fanCount: lastFanCountForIndicator)
        case .speedStepsTemp:
            button.image = renderSpeedStepsImage(pct: lastAvgFanPct)
        case .tempOverBar:
            button.image = renderTempOverBarImage(tempText: lastTempTextForIndicator, pct: lastAvgFanPct, fanCG: fanCGImages[safeIdx])
        default:
            button.image = fanFrames[safeIdx]
        }
    }

    private func renderTemplateImage(size: NSSize, draw: (CGContext, NSSize) -> Void) -> NSImage {
        let scale: CGFloat = 2.0
        let pixelW = max(1, Int((size.width * scale).rounded()))
        let pixelH = max(1, Int((size.height * scale).rounded()))
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: pixelW,
            height: pixelH,
            bitsPerComponent: 8,
            bytesPerRow: pixelW * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return fanFrames.first ?? NSImage(size: size)
        }
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.scaleBy(x: scale, y: scale)
        draw(ctx, size)
        guard let cgImage = ctx.makeImage() else {
            return fanFrames.first ?? NSImage(size: size)
        }
        let img = NSImage(cgImage: cgImage, size: size)
        img.isTemplate = true
        return img
    }

    private func renderSpeedRingImage(pct: Double, fanCG: CGImage) -> NSImage {
        let clamped = max(0.0, min(1.0, pct))
        return renderTemplateImage(size: NSSize(width: 18, height: 18)) { ctx, sz in
            let cx = sz.width / 2.0
            let cy = sz.height / 2.0
            let radius: CGFloat = 7.6

            // Track ring
            ctx.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.28))
            ctx.setLineWidth(1.8)
            ctx.addArc(center: CGPoint(x: cx, y: cy), radius: radius, startAngle: 0, endAngle: .pi * 2.0, clockwise: false)
            ctx.strokePath()

            // Active fill arc clockwise from 12 o'clock
            if clamped > 0.01 {
                let startA = CGFloat.pi / 2.0
                let endA = startA - (CGFloat.pi * 2.0 * CGFloat(clamped))
                ctx.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1.0))
                ctx.setLineCap(.round)
                ctx.addArc(center: CGPoint(x: cx, y: cy), radius: radius, startAngle: startA, endAngle: endA, clockwise: true)
                ctx.strokePath()
            }

            // Inner pre-rasterized fan icon
            ctx.saveGState()
            ctx.setAlpha(clamped > 0.01 ? 1.0 : 0.60)
            let fanSize: CGFloat = 10.2
            ctx.draw(fanCG, in: CGRect(x: cx - fanSize / 2.0, y: cy - fanSize / 2.0, width: fanSize, height: fanSize))
            ctx.restoreGState()
        }
    }

    private func renderSpeedArcImage(pct: Double, fanCG: CGImage) -> NSImage {
        let clamped = max(0.0, min(1.0, pct))
        return renderTemplateImage(size: NSSize(width: 18, height: 18)) { ctx, sz in
            let cx = sz.width / 2.0
            let cy = sz.height / 2.0 - 0.5
            let radius: CGFloat = 7.8
            let startDeg: CGFloat = 215.0
            let sweepDeg: CGFloat = 250.0
            let startA = startDeg * .pi / 180.0
            let endTrackA = (startDeg - sweepDeg) * .pi / 180.0

            ctx.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.28))
            ctx.setLineWidth(1.9)
            ctx.setLineCap(.round)
            ctx.addArc(center: CGPoint(x: cx, y: cy), radius: radius, startAngle: startA, endAngle: endTrackA, clockwise: true)
            ctx.strokePath()

            if clamped > 0.01 {
                let endFillA = (startDeg - sweepDeg * CGFloat(clamped)) * .pi / 180.0
                ctx.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1.0))
                ctx.addArc(center: CGPoint(x: cx, y: cy), radius: radius, startAngle: startA, endAngle: endFillA, clockwise: true)
                ctx.strokePath()
            }

            ctx.saveGState()
            ctx.setAlpha(clamped > 0.01 ? 1.0 : 0.60)
            let fanSize: CGFloat = 9.5
            ctx.draw(fanCG, in: CGRect(x: cx - fanSize / 2.0, y: cy - fanSize / 2.0, width: fanSize, height: fanSize))
            ctx.restoreGState()
        }
    }

    private func renderDualBarsImage(leftPct: Double, rightPct: Double, fanCount: Int) -> NSImage {
        let isDual = (fanCount >= 2)
        let width: CGFloat = isDual ? 12.0 : 7.0
        return renderTemplateImage(size: NSSize(width: width, height: 16)) { ctx, sz in
            let barH: CGFloat = 13.5
            let barY = (sz.height - barH) / 2.0
            let loads: [Double] = isDual ? [leftPct, rightPct] : [leftPct]

            for (idx, rawPct) in loads.enumerated() {
                let pct = max(0.0, min(1.0, rawPct))
                let bx: CGFloat = isDual ? (1.5 + CGFloat(idx) * 5.2) : 1.9
                let track = CGPath(roundedRect: CGRect(x: bx, y: barY, width: 3.2, height: barH), cornerWidth: 1.5, cornerHeight: 1.5, transform: nil)
                ctx.addPath(track)
                ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.28))
                ctx.fillPath()

                if pct > 0.01 {
                    let fh = max(2.8, barH * CGFloat(pct))
                    let fill = CGPath(roundedRect: CGRect(x: bx, y: barY, width: 3.2, height: fh), cornerWidth: 1.5, cornerHeight: 1.5, transform: nil)
                    ctx.addPath(fill)
                    ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1.0))
                    ctx.fillPath()
                }
            }
        }
    }

    private func renderSpeedStepsImage(pct: Double) -> NSImage {
        let clamped = max(0.0, min(1.0, pct))
        let activeBars = clamped <= 0.01 ? 0 : min(4, Int(ceil(clamped * 4.0)))
        return renderTemplateImage(size: NSSize(width: 17, height: 16)) { ctx, _ in
            let baseY: CGFloat = 1.5
            let heights: [CGFloat] = [4.0, 7.0, 10.0, 13.0]
            for i in 0..<4 {
                let bx = 1.0 + CGFloat(i) * 4.0
                let bh = heights[i]
                let path = CGPath(roundedRect: CGRect(x: bx, y: baseY, width: 2.5, height: bh), cornerWidth: 1.2, cornerHeight: 1.2, transform: nil)
                ctx.addPath(path)
                let alpha: CGFloat = (i < activeBars) ? 1.0 : 0.28
                ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: alpha))
                ctx.fillPath()
            }
        }
    }

    private func renderTempOverBarImage(tempText: String, pct: Double, fanCG: CGImage) -> NSImage {
        let clamped = max(0.0, min(1.0, pct))
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11.2, weight: .medium)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.black
        ]
        let textSize = (tempText as NSString).size(withAttributes: attrs)
        let barW = max(26.0, ceil(textSize.width))
        let totalW = ceil(18.0 + barW + 2.0)
        let totalH: CGFloat = 20.0

        let scale: CGFloat = 2.0
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(totalW * scale),
            pixelsHigh: Int(totalH * scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return fanFrames.first ?? NSImage(size: NSSize(width: totalW, height: totalH))
        }

        NSGraphicsContext.saveGraphicsState()
        if let nsCtx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = nsCtx
            let ctx = nsCtx.cgContext
            ctx.scaleBy(x: scale, y: scale)
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)

            // Left: pre-rasterized fan icon
            ctx.saveGState()
            ctx.setAlpha(clamped > 0.01 ? 1.0 : 0.60)
            ctx.draw(fanCG, in: CGRect(x: 1.0, y: (totalH - 14.0) / 2.0, width: 14.0, height: 14.0))
            ctx.restoreGState()

            // Right top: crisp temperature text
            let textX: CGFloat = 18.0
            let textY: CGFloat = 5.5
            (tempText as NSString).draw(at: CGPoint(x: textX, y: textY), withAttributes: attrs)

            // Right bottom: sleek 2.5pt horizontal RPM load bar
            let barH: CGFloat = 2.5
            let barY: CGFloat = 2.0
            let track = CGPath(roundedRect: CGRect(x: textX, y: barY, width: barW, height: barH), cornerWidth: 1.25, cornerHeight: 1.25, transform: nil)
            ctx.addPath(track)
            ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.28))
            ctx.fillPath()

            if clamped > 0.01 {
                let fillW = max(3.0, barW * CGFloat(clamped))
                let fill = CGPath(roundedRect: CGRect(x: textX, y: barY, width: fillW, height: barH), cornerWidth: 1.25, cornerHeight: 1.25, transform: nil)
                ctx.addPath(fill)
                ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1.0))
                ctx.fillPath()
            }
        }
        NSGraphicsContext.restoreGraphicsState()

        let img = NSImage(size: NSSize(width: totalW, height: totalH))
        img.addRepresentation(rep)
        img.isTemplate = true
        return img
    }

    private func updateAnimationSpeed() {
        let avgRpm = manager.fans.isEmpty ? 0.0 : (manager.fans.map(\.currentRPM).reduce(0, +) / Double(manager.fans.count))
        let avgMaxRpm = manager.fans.isEmpty ? 6500.0 : (manager.fans.map(\.maxRPM).reduce(0, +) / Double(manager.fans.count))
        let configuredFPS = manager.menuBarAnimationMode.targetFPS(
            isOnBattery: manager.isOnBattery,
            isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled
        )

        targetAngularVelocity = MenuBarAnimationMode.angularVelocityForRPMRatio(
            rpm: avgRpm,
            maxRPM: avgMaxRpm > 0 ? avgMaxRpm : 6500.0,
            isOverheating: manager.isOverheating,
            fps: max(15, configuredFPS)
        )
        syncAnimationTimer()
    }

    private func updateStatusText() {
        guard let button = statusItem?.button else { return }

        let temp = manager.currentDisplayIntTemp
        let unitSym = manager.tempUnitSymbol
        let tempText = "\(temp)\(unitSym)"
        let fans = manager.fans
        let layoutStyle = manager.menuBarLayoutStyle

        let leftRpm: Int
        let rightRpm: Int
        let leftPct: Double
        let rightPct: Double
        if fans.count >= 2 {
            leftRpm = fans[0].displayRPM
            rightRpm = fans[1].displayRPM
            leftPct = (fans[0].currentRPM >= 100.0) ? (fans[0].percentage / 100.0) : 0.0
            rightPct = (fans[1].currentRPM >= 100.0) ? (fans[1].percentage / 100.0) : 0.0
        } else if let first = fans.first {
            leftRpm = first.displayRPM
            rightRpm = first.displayRPM
            let p = (first.currentRPM >= 100.0) ? (first.percentage / 100.0) : 0.0
            leftPct = p
            rightPct = p
        } else {
            leftRpm = 0
            rightRpm = 0
            leftPct = 0.0
            rightPct = 0.0
        }

        let avgPct = (fans.count >= 2) ? ((leftPct + rightPct) / 2.0) : leftPct
        let fanCount = fans.count
        let shouldShowRPM: Bool
        if fanCount >= 2 {
            shouldShowRPM = (leftRpm > 0 || rightRpm > 0)
        } else if fanCount == 1 {
            shouldShowRPM = (leftRpm > 0)
        } else {
            shouldShowRPM = false
        }

        // Quantize indicator load to 5% steps (0..20) so minor tachometer jitter triggers zero redraws
        let leftStep = Int((leftPct * 20.0).rounded())
        let rightStep = Int((rightPct * 20.0).rounded())
        let avgStep = Int((avgPct * 20.0).rounded())

        let statusKey: String
        if layoutStyle.isIndicatorStyle {
            statusKey = "\(layoutStyle.rawValue)|\(tempText)|\(leftStep)|\(rightStep)|\(avgStep)|\(fanCount)"
        } else {
            statusKey = "\(layoutStyle.rawValue)|\(tempText)|\(leftRpm)|\(rightRpm)|\(fanCount)|\(shouldShowRPM)"
        }
        if statusKey == lastRenderedStatusKey {
            return
        }
        lastRenderedStatusKey = statusKey

        // Cache quantized visual state for indicator renderers & animation ticks
        lastLeftFanPct = Double(leftStep) / 20.0
        lastRightFanPct = Double(rightStep) / 20.0
        lastAvgFanPct = Double(avgStep) / 20.0
        lastFanCountForIndicator = fanCount
        lastTempTextForIndicator = tempText

        // 1. Compact RPM-Indicator-Only Layouts (no numeric RPMs)
        if layoutStyle.isIndicatorStyle {
            if layoutStyle == .tempOverBar {
                button.title = ""
                button.imagePosition = .imageOnly
            } else {
                button.imagePosition = .imageLeading
                let font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
                button.attributedTitle = NSAttributedString(string: tempText, attributes: [.font: font])
            }
            applyStatusImage(frameIndex: currentDisplayedFrameIndex)
            return
        }

        // 2. Classic Fan Icon + Numeric / Minimal Layouts
        applyStatusImage(frameIndex: currentDisplayedFrameIndex)

        if layoutStyle == .iconOnly {
            button.title = ""
            button.imagePosition = .imageOnly
            return
        }
        button.imagePosition = .imageLeading

        if layoutStyle == .tempOnly {
            let font = NSFont.systemFont(ofSize: 13.0, weight: .regular)
            button.attributedTitle = NSAttributedString(
                string: tempText,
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
                string: tempText,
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
                str.append(NSAttributedString(string: tempText, attributes: tempAttrs))
                button.attributedTitle = str
            } else {
                let font = NSFont.systemFont(ofSize: 12.0, weight: .regular)
                let str = "\(leftRpm) rpm   \(tempText)"
                button.attributedTitle = NSAttributedString(string: str, attributes: [.font: font])
            }

        case .singleLineAvg:
            let font = NSFont.systemFont(ofSize: 12.0, weight: .regular)
            let avg = (leftRpm + rightRpm) / max(1, fanCount)
            let str = "\(tempText) • \(avg) RPM"
            button.attributedTitle = NSAttributedString(string: str, attributes: [.font: font])

        case .singleLineDual:
            let font = NSFont.systemFont(ofSize: 12.0, weight: .regular)
            let str = "\(leftRpm) / \(rightRpm) RPM • \(tempText)"
            button.attributedTitle = NSAttributedString(string: str, attributes: [.font: font])

        case .tempOverBar, .speedRingTemp, .speedArcTemp, .dualBarsTemp, .speedStepsTemp, .tempOnly, .rpmOnly, .iconOnly:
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

        // Layout style submenu (Compact RPM Indicators + Full/Minimal)
        let layoutMenu = NSMenu()
        for layout in MenuBarLayoutStyle.allCases.filter(\.isIndicatorStyle) {
            let item = NSMenuItem(title: layout.rawValue, action: #selector(didSelectLayoutStyle(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = layout
            item.state = (manager.menuBarLayoutStyle == layout) ? .on : .off
            layoutMenu.addItem(item)
        }
        layoutMenu.addItem(NSMenuItem.separator())
        for layout in MenuBarLayoutStyle.allCases.filter({ !$0.isIndicatorStyle }) {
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
            lastRenderedStatusKey = ""
            updateStatusText()
            syncAnimationTimer()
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
