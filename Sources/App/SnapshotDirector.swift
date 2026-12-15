import AppKit
import SwiftUI
import Foundation

/// Hidden marketing mode: `FanControl --snapshot <outputDir>`
/// Renders the real SwiftUI/AppKit views across key scenarios and saves Retina PNGs.
/// Never writes to SMC hardware and leaves user preferences untouched.
@MainActor
enum SnapshotDirector {
    nonisolated static let outputDir: URL? = {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
            return URL(fileURLWithPath: args[i + 1])
        }
        return nil
    }()

    nonisolated static var isActive: Bool { outputDir != nil }

    static func run(window: NSWindow, manager: FanManager, uiState: UIState) async {
        guard let outputDir else { return }
        try? FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let defaultsDomain = Bundle.main.bundleIdentifier ?? "com.macfancontrol.curveapp"
        let savedDefaults = UserDefaults.standard.persistentDomain(forName: defaultsDomain)

        // Stop hardware polling so simulated telemetry stays deterministic and zero SMC writes occur
        manager.stopPolling()
        manager.isDirectRoot = false
        manager.isHelperConnected = true
        manager.isOverheating = false
        manager.isSystemSleeping = false
        manager.temperatureUnit = .celsius
        manager.curveTempSource = .cpuAverage
        manager.menuBarTempSource = .cpuAverage
        manager.menuBarLayoutStyle = .stackedDual
        manager.menuBarAnimationMode = .eco
        manager.activePreset = .balanced
        manager.activeMode = .curve
        manager.linkFans = true
        manager.hysteresisBand = 2.0
        manager.criticalThreshold = 100.0
        manager.manualRPM = 3600
        manager.manualRPMRight = 4400
        let demoTemp = 71.4
        let demoPct = CurveEngine.evaluateOnCurve(temp: demoTemp, points: ProfilePreset.balanced.defaultPoints)
        let demoTargetRPM = (1200.0 + (6500.0 - 1200.0) * (demoPct / 100.0)).rounded()
        manager.currentCommandedPercentage = demoPct
        manager.statusMessage = String(format: "Curve Active: %.1f°C (%.0f%%) • Target: %.0f RPM", demoTemp, demoPct, demoTargetRPM)

        manager.thermals = ThermalData(
            cpuAvg: demoTemp,
            cpuPeak: 75.8,
            gpu: 66.2,
            rawCpuAvg: demoTemp,
            rawCpuPeak: 75.8,
            rawGpu: 66.2,
            battery: 32.0,
            storage: 37.4,
            thermalPressure: .nominal
        )
        manager.tempHistory = [
            48.2, 49.4, 51.0, 53.6, 56.8, 60.2, 63.4, 66.5, 69.0, 71.2,
            73.5, 74.8, 75.1, 74.2, 73.0, 72.4, 71.9, 71.5, 71.2, 71.6,
            72.0, 71.8, 71.5, 71.3, 71.1, 71.4, 71.6, 71.5, 71.4, 71.4
        ]
        manager.fans = [
            FanData(index: 0, name: "Left Fan (CPU)", currentRPM: demoTargetRPM, rawRPM: demoTargetRPM + 4, displayRPM: Int(demoTargetRPM), minRPM: 1200, maxRPM: 6500, targetRPM: demoTargetRPM, modeRaw: 1),
            FanData(index: 1, name: "Right Fan (GPU)", currentRPM: demoTargetRPM - 30, rawRPM: demoTargetRPM - 28, displayRPM: Int(demoTargetRPM - 30), minRPM: 1200, maxRPM: 6500, targetRPM: demoTargetRPM, modeRaw: 1)
        ]

        let fixedSize = NSSize(width: 860, height: 860)
        let contentView = ContentView(manager: manager, uiState: uiState)
        window.contentViewController = NSHostingController(rootView: contentView)
        window.setContentSize(fixedSize)
        window.center()

        // 1. Hero Dark Mode (Curve Control + Live Operating Puck)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        window.appearance = NSAppearance(named: .darkAqua)
        window.makeKeyAndOrderFront(nil)
        await pause(900)
        captureWindow(window, name: "hero-dark.png")

        // 2. Hero Light Mode (Curve Control + Live Operating Puck)
        NSApp.appearance = NSAppearance(named: .aqua)
        window.appearance = NSAppearance(named: .aqua)
        await pause(900)
        captureWindow(window, name: "hero-light.png")

        // 3. Manual Split Control (Independent Left CPU / Right GPU Sliders, Dark Mode)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        window.appearance = NSAppearance(named: .darkAqua)
        manager.linkFans = false
        manager.activeMode = .manual
        manager.manualRPM = 3400
        manager.manualRPMRight = 4650
        manager.statusMessage = "Manual L: 3400 • R: 4650 RPM"
        manager.fans = [
            FanData(index: 0, name: "Left Fan (CPU)", currentRPM: 3400, rawRPM: 3402, displayRPM: 3400, minRPM: 1200, maxRPM: 6500, targetRPM: 3400, modeRaw: 1),
            FanData(index: 1, name: "Right Fan (GPU)", currentRPM: 4650, rawRPM: 4648, displayRPM: 4650, minRPM: 1200, maxRPM: 6500, targetRPM: 4650, modeRaw: 1)
        ]
        await pause(900)
        captureWindow(window, name: "manual-split.png")

        // Restore curve mode for popover & preferences captures
        manager.linkFans = true
        manager.activeMode = .curve
        manager.fans = [
            FanData(index: 0, name: "Left Fan (CPU)", currentRPM: demoTargetRPM, rawRPM: demoTargetRPM + 4, displayRPM: Int(demoTargetRPM), minRPM: 1200, maxRPM: 6500, targetRPM: demoTargetRPM, modeRaw: 1),
            FanData(index: 1, name: "Right Fan (GPU)", currentRPM: demoTargetRPM - 30, rawRPM: demoTargetRPM - 28, displayRPM: Int(demoTargetRPM - 30), minRPM: 1200, maxRPM: 6500, targetRPM: demoTargetRPM, modeRaw: 1)
        ]

        // 4. Interactive Menu Bar Popover (standalone dark card)
        let popoverRoot = MenuBarPopoverView(
            manager: manager,
            onOpenMainWindow: {},
            onOpenSettings: {},
            onOpenAbout: {},
            onQuit: {}
        )
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color(red: 0.125, green: 0.133, blue: 0.153))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.12), lineWidth: 1))
        )
        .padding(18)
        .background(Color(red: 0.08, green: 0.09, blue: 0.11))

        let popHosting = NSHostingController(rootView: popoverRoot)
        let popSize = popHosting.sizeThatFits(in: NSSize(width: 376, height: 1000))
        let popWindow = NSWindow(
            contentRect: NSRect(origin: .zero, size: NSSize(width: 376, height: ceil(popSize.height))),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        popWindow.appearance = NSAppearance(named: .darkAqua)
        popWindow.isOpaque = true
        popWindow.backgroundColor = NSColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 1.0)
        popWindow.contentViewController = popHosting
        popWindow.center()
        popWindow.makeKeyAndOrderFront(nil)
        await pause(700)
        captureContentView(popWindow, name: "popover-dark.png")
        popWindow.orderOut(nil)

        // 5. Preferences & Safety Guards Window (Dark Mode)
        let prefsHosting = NSHostingController(rootView: SettingsSheetView(manager: manager, onDismiss: {}))
        let prefsWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 580, height: 640),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        prefsWindow.title = "Preferences & Safety Guards"
        prefsWindow.appearance = NSAppearance(named: .darkAqua)
        prefsWindow.contentViewController = prefsHosting
        prefsWindow.center()
        prefsWindow.makeKeyAndOrderFront(nil)
        await pause(800)
        captureWindow(prefsWindow, name: "preferences-dark.png")

        // 6. Scroll Preferences down to the Menu Bar & Display Units section to capture layout preview badges
        if let scrollView = findScrollView(in: prefsWindow.contentView) {
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: 1260))
            scrollView.reflectScrolledClipView(scrollView.contentView)
            await pause(500)
            captureWindow(prefsWindow, name: "preferences-menubar.png")
        }
        prefsWindow.orderOut(nil)

        // Restore user defaults cleanly
        if let savedDefaults {
            UserDefaults.standard.setPersistentDomain(savedDefaults, forName: defaultsDomain)
        } else {
            UserDefaults.standard.removePersistentDomain(forName: defaultsDomain)
        }

        NSApp.terminate(nil)
    }

    private static func pause(_ ms: Int) async {
        try? await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000)
    }

    private static func findScrollView(in view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        if let sv = view as? NSScrollView { return sv }
        for sub in view.subviews {
            if let found = findScrollView(in: sub) { return found }
        }
        return nil
    }

    private static func captureWindow(_ window: NSWindow, name: String) {
        guard let outputDir, let view = window.contentView?.superview ?? window.contentView else { return }
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        let rect = view.bounds
        guard let rep = view.bitmapImageRepForCachingDisplay(in: rect) else { return }
        view.cacheDisplay(in: rect, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: outputDir.appendingPathComponent(name))
        }
    }

    private static func captureContentView(_ window: NSWindow, name: String) {
        guard let outputDir, let view = window.contentView else { return }
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        let rect = view.bounds
        guard let rep = view.bitmapImageRepForCachingDisplay(in: rect) else { return }
        view.cacheDisplay(in: rect, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: outputDir.appendingPathComponent(name))
        }
    }
}
