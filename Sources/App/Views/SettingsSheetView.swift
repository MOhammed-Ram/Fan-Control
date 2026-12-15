import SwiftUI

public struct SettingsSheetView: View {
    @ObservedObject var manager: FanManager
    public var onDismiss: () -> Void

    public init(manager: FanManager, onDismiss: @escaping () -> Void) {
        self.manager = manager
        self.onDismiss = onDismiss
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            // Header
            HStack {
                Text("Preferences & Safety Guards")
                    .font(.title2)
                    .fontWeight(.bold)
                Spacer()
                Button("Done") {
                    onDismiss()
                }
                .keyboardShortcut(.defaultAction)
            }

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // Safety Section
                    GroupBox(label: Label("Thermal Safety Failsafes", systemImage: "shield.lefthalf.filled")) {
                        VStack(alignment: .leading, spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("Emergency Overheat Threshold:")
                                        .font(.subheadline)
                                    Spacer()
                                    Text(manager.formatTemp(manager.criticalThreshold, decimals: 0))
                                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                                        .foregroundColor(.red)
                                }
                                Text("When Curve or Manual mode is active, if any SoC die exceeds this temperature, fans immediately ramp to 100% full blast and send a macOS alert notification.")
                                    .font(.caption)
                                    .foregroundColor(.secondary)

                                Slider(
                                    value: Binding(
                                        get: { manager.criticalThreshold },
                                        set: {
                                            manager.criticalThreshold = $0
                                            manager.saveSettings()
                                        }
                                    ),
                                    in: 90...105,
                                    step: 1
                                )
                            }

                            Divider()

                            VStack(alignment: .leading, spacing: 6) {
                                Text("Fan Curve Driving Metric:")
                                    .font(.subheadline)

                                Picker("", selection: Binding(
                                    get: { manager.curveTempSource },
                                    set: {
                                        manager.curveTempSource = $0
                                        manager.saveSettings()
                                    }
                                )) {
                                    ForEach(CurveTempSource.allCases) { source in
                                        Text(source.shortName).tag(source)
                                    }
                                }
                                .pickerStyle(.segmented)
                                .labelsHidden()

                                Text("• CPU Avg: Smooth, progressive ramp based on bulk CPU thermal mass.\n• CPU+GPU: Driven by whichever processor subsystem is hotter.\n• CPU Peak: Reacts immediately to single-core bursts.\n• GPU: Driven exclusively by Apple Silicon GPU die temperature.")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }

                            Divider()

                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("Hysteresis Deadband:")
                                        .font(.subheadline)
                                    Spacer()
                                    let hystDisplay = (manager.temperatureUnit == .fahrenheit)
                                        ? String(format: "%.1f°F", manager.hysteresisBand * 1.8)
                                        : String(format: "%.1f°C", manager.hysteresisBand)
                                    Text(hystDisplay)
                                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                                        .foregroundColor(.accentColor)
                                }
                                Text("Prevents fan RPM flutter and oscillation by delaying fan spin-down until temperatures drop by at least this amount.")
                                    .font(.caption)
                                    .foregroundColor(.secondary)

                                Slider(
                                    value: Binding(
                                        get: { manager.hysteresisBand },
                                        set: {
                                            manager.hysteresisBand = $0
                                            manager.saveSettings()
                                        }
                                    ),
                                    in: 0.5...5.0,
                                    step: 0.5
                                )
                            }
                        }
                        .padding(8)
                    }

                    // Notifications & Alerts Section
                    GroupBox(label: Label("Notifications & Alerts", systemImage: "bell.badge.fill")) {
                        VStack(alignment: .leading, spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Toggle("Enable Thermal Emergency Notifications", isOn: Binding(
                                    get: { manager.enableOverheatNotifications },
                                    set: {
                                        manager.enableOverheatNotifications = $0
                                        manager.saveSettings()
                                        if $0 { manager.requestNotificationPermissionIfNeeded() }
                                    }
                                ))
                                .font(.subheadline)
                                Text("Sends a macOS notification banner if sustained SoC temperatures exceed the emergency overheat threshold.")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }

                            Divider()

                            VStack(alignment: .leading, spacing: 3) {
                                Toggle("Notify on Battery / Power Adapter Profile Switch", isOn: Binding(
                                    get: { manager.enablePowerSwitchNotifications },
                                    set: {
                                        manager.enablePowerSwitchNotifications = $0
                                        manager.saveSettings()
                                        if $0 { manager.requestNotificationPermissionIfNeeded() }
                                    }
                                ))
                                .font(.subheadline)
                                Text("Sends a notification when the fan curve preset automatically changes between Battery and AC Power Adapter.")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }

                            Divider()

                            Toggle("Play Alert Sound with Notifications", isOn: Binding(
                                get: { manager.enableNotificationSound },
                                set: {
                                    manager.enableNotificationSound = $0
                                    manager.saveSettings()
                                }
                            ))
                            .font(.subheadline)

                            HStack(spacing: 10) {
                                Button(action: { manager.sendTestNotification() }) {
                                    Label("Send Test Notification", systemImage: "paperplane.fill")
                                        .font(.caption)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)

                                Button(action: { manager.openSystemNotificationSettings() }) {
                                    Label("macOS Notification Settings...", systemImage: "gear")
                                        .font(.caption)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)

                                Spacer()
                            }
                        }
                        .padding(8)
                    }

                    // Acoustic Smoothing & Fan Ramping
                    GroupBox(label: Label("Acoustic Smoothing & Fan Ramping", systemImage: "waveform.path")) {
                        VStack(alignment: .leading, spacing: 14) {
                            // Acceleration Slew Rate
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("Acceleration Slew Limit (Ramp Up):")
                                        .font(.subheadline)
                                    Spacer()
                                    Text("\(Int(manager.rampUpRate)) RPM/s")
                                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                                        .foregroundColor(.accentColor)
                                }
                                Text("Caps maximum fan acceleration rate. Prevents abrupt, audible spin-up revs during quick CPU spikes.")
                                    .font(.caption)
                                    .foregroundColor(.secondary)

                                Slider(
                                    value: Binding(
                                        get: { manager.rampUpRate },
                                        set: {
                                            manager.rampUpRate = $0
                                            manager.saveSettings()
                                        }
                                    ),
                                    in: 30...400,
                                    step: 10
                                )
                            }

                            Divider()

                            // Deceleration Slew Rate
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("Deceleration Slew Limit (Ramp Down):")
                                        .font(.subheadline)
                                    Spacer()
                                    Text("\(Int(manager.rampDownRate)) RPM/s")
                                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                                        .foregroundColor(.accentColor)
                                }
                                Text("Caps maximum fan deceleration rate. Ensures fans spin down smoothly and quietly when workload drops.")
                                    .font(.caption)
                                    .foregroundColor(.secondary)

                                Slider(
                                    value: Binding(
                                        get: { manager.rampDownRate },
                                        set: {
                                            manager.rampDownRate = $0
                                            manager.saveSettings()
                                        }
                                    ),
                                    in: 20...200,
                                    step: 10
                                )
                            }

                            Divider()

                            // Thermal Spike EMA Factor
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("Thermal Filter Smoothing (EMA Alpha):")
                                        .font(.subheadline)
                                    Spacer()
                                    Text(String(format: "%.2f", manager.tempSmoothingAlpha))
                                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                                        .foregroundColor(.accentColor)
                                }
                                Text("Exponential Moving Average filter applied to temperatures. Lower values filter noisy spikes; higher values react faster.")
                                    .font(.caption)
                                    .foregroundColor(.secondary)

                                Slider(
                                    value: Binding(
                                        get: { manager.tempSmoothingAlpha },
                                        set: {
                                            manager.tempSmoothingAlpha = $0
                                            manager.saveSettings()
                                        }
                                    ),
                                    in: 0.10...0.80,
                                    step: 0.05
                                )
                            }
                        }
                        .padding(8)
                    }

                    // Hardware, Fan Synchronization & Power Adapter Automation
                    GroupBox(label: Label("Fan Behavior & Power Automation", systemImage: "fanblades")) {
                        VStack(alignment: .leading, spacing: 12) {
                            Toggle("Synchronize Left & Right Fans", isOn: Binding(
                                get: { manager.linkFans },
                                set: {
                                    manager.linkFans = $0
                                    if $0 { manager.manualRPMRight = manager.manualRPM }
                                    manager.saveSettings()
                                    manager.applyFanControl()
                                }
                            ))
                            .font(.subheadline)

                            Text("When enabled, both fans run at synchronized speeds. When disabled, Left Fan tracks CPU thermals while Right Fan tracks GPU thermals in Curve mode, and independent Left/Right sliders are unlocked in Manual mode.")
                                .font(.caption)
                                .foregroundColor(.secondary)

                            Divider()

                            Toggle("Automatically Switch Curve Preset on Battery vs. Power Adapter", isOn: Binding(
                                get: { manager.autoSwitchPowerProfile },
                                set: {
                                    manager.autoSwitchPowerProfile = $0
                                    manager.saveSettings()
                                }
                            ))
                            .font(.subheadline)

                            if manager.autoSwitchPowerProfile {
                                HStack(spacing: 16) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("On Battery Power:")
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                        Picker("", selection: Binding(
                                            get: { manager.batteryPreset },
                                            set: {
                                                manager.batteryPreset = $0
                                                manager.saveSettings()
                                                if manager.isOnBattery { manager.selectPreset($0) }
                                            }
                                        )) {
                                            ForEach(ProfilePreset.allCases) { preset in
                                                Text(preset.rawValue).tag(preset)
                                            }
                                        }
                                        .labelsHidden()
                                    }

                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("On AC Power Adapter:")
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                        Picker("", selection: Binding(
                                            get: { manager.acPreset },
                                            set: {
                                                manager.acPreset = $0
                                                manager.saveSettings()
                                                if !manager.isOnBattery { manager.selectPreset($0) }
                                            }
                                        )) {
                                            ForEach(ProfilePreset.allCases) { preset in
                                                Text(preset.rawValue).tag(preset)
                                            }
                                        }
                                        .labelsHidden()
                                    }
                                }
                            }
                        }
                        .padding(8)
                    }

                    // Menu Bar & Units Configuration
                    GroupBox(label: Label("Menu Bar & Display Units", systemImage: "menubar.dock.rectangle")) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Temperature Display Unit:")
                                    .font(.subheadline)
                                Spacer()
                                Picker("", selection: Binding(
                                    get: { manager.temperatureUnit },
                                    set: {
                                        manager.temperatureUnit = $0
                                        manager.saveSettings()
                                    }
                                )) {
                                    ForEach(TemperatureUnit.allCases) { unit in
                                        Text(unit.rawValue).tag(unit)
                                    }
                                }
                                .pickerStyle(.segmented)
                                .labelsHidden()
                                .frame(width: 230)
                            }

                            Divider()

                            Text("Primary Status Bar Temperature Metric:")
                                .font(.subheadline)

                            Picker("", selection: Binding(
                                get: { manager.menuBarTempSource },
                                set: {
                                    manager.menuBarTempSource = $0
                                    UserDefaults.standard.set(true, forKey: "UserExplicitlySetMenuBarTempSource")
                                    manager.saveSettings()
                                }
                            )) {
                                Text("CPU Core Average").tag(MenuBarTempSource.cpuAverage)
                                Text("Peak CPU Core").tag(MenuBarTempSource.cpuPeak)
                                Text("GPU Die").tag(MenuBarTempSource.gpuDie)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()

                            Text("• CPU Core Average: Computed across all CPU core die sensors.\n• Peak CPU Core: The single hottest CPU core die reading.\n• GPU Die: Apple Silicon GPU die temperature.")
                                .font(.caption)
                                .foregroundColor(.secondary)

                            Divider()

                            Text("Status Bar Layout Style:")
                                .font(.subheadline)

                            VStack(alignment: .leading, spacing: 6) {
                                Text("Compact RPM Indicators (No RPM Digits)")
                                    .font(.caption)
                                    .fontWeight(.semibold)
                                    .foregroundColor(.accentColor)

                                ForEach(MenuBarLayoutStyle.allCases.filter(\.isIndicatorStyle)) { layout in
                                    let isSelected = (manager.menuBarLayoutStyle == layout)
                                    Button(action: {
                                        manager.menuBarLayoutStyle = layout
                                        manager.saveSettings()
                                    }) {
                                        HStack(alignment: .center, spacing: 10) {
                                            Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                                                .font(.system(size: 12))
                                                .foregroundColor(isSelected ? .accentColor : .secondary)
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(layout.rawValue.replacingOccurrences(of: "Compact: ", with: ""))
                                                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                                                    .foregroundColor(.primary)
                                                Text(layout.shortDescription)
                                                    .font(.system(size: 10.5))
                                                    .foregroundColor(.secondary)
                                                    .fixedSize(horizontal: false, vertical: true)
                                            }
                                            Spacer(minLength: 8)
                                            MenuBarLayoutPreviewBadge(layout: layout, manager: manager)
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 6)
                                        .background(
                                            RoundedRectangle(cornerRadius: 7)
                                                .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.03))
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 7)
                                                        .stroke(isSelected ? Color.accentColor.opacity(0.45) : Color.clear, lineWidth: 1)
                                                )
                                        )
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }

                                Text("Full Numeric & Minimal Layouts")
                                    .font(.caption)
                                    .fontWeight(.semibold)
                                    .foregroundColor(.secondary)
                                    .padding(.top, 4)

                                ForEach(MenuBarLayoutStyle.allCases.filter { !$0.isIndicatorStyle }) { layout in
                                    let isSelected = (manager.menuBarLayoutStyle == layout)
                                    Button(action: {
                                        manager.menuBarLayoutStyle = layout
                                        manager.saveSettings()
                                    }) {
                                        HStack(alignment: .center, spacing: 10) {
                                            Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                                                .font(.system(size: 12))
                                                .foregroundColor(isSelected ? .accentColor : .secondary)
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(layout.rawValue)
                                                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                                                    .foregroundColor(.primary)
                                                Text(layout.shortDescription)
                                                    .font(.system(size: 10.5))
                                                    .foregroundColor(.secondary)
                                                    .fixedSize(horizontal: false, vertical: true)
                                            }
                                            Spacer(minLength: 8)
                                            MenuBarLayoutPreviewBadge(layout: layout, manager: manager)
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 6)
                                        .background(
                                            RoundedRectangle(cornerRadius: 7)
                                                .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.03))
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 7)
                                                        .stroke(isSelected ? Color.accentColor.opacity(0.45) : Color.clear, lineWidth: 1)
                                                )
                                        )
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }

                            Divider()

                            Text("Menu Bar Fan Icon Animation (Energy Impact):")
                                .font(.subheadline)

                            Picker("", selection: Binding(
                                get: { manager.menuBarAnimationMode },
                                set: {
                                    manager.menuBarAnimationMode = $0
                                    manager.saveSettings()
                                }
                            )) {
                                ForEach(MenuBarAnimationMode.allCases) { mode in
                                    Text(mode.shortName).tag(mode)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()

                            Text("• Static: Zero animation wakeups (lowest CPU & best battery).\n• Eco (Recommended): 15 FPS pre-rasterized spin on AC; automatically pauses to Static on Battery, Low Power Mode, or 0 RPM.\n• Smooth: 30 FPS on AC, 15 FPS on Battery, pauses in Low Power Mode.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        .padding(8)
                    }

                    // Background & System Integration Section
                    GroupBox(label: Label("Background Execution & Installation", systemImage: "macwindow.and.cursorarrow")) {
                        VStack(alignment: .leading, spacing: 12) {
                            // Launch at Login
                            VStack(alignment: .leading, spacing: 3) {
                                Toggle("Launch at Login (Start with macOS)", isOn: Binding(
                                    get: { manager.startAtLogin },
                                    set: { manager.setStartAtLogin($0) }
                                ))
                                .font(.subheadline)
                                Text("Automatically launches Fan Control in the background on system boot and user login.")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }

                            Divider()

                            // Run as Menu Bar Only (Hide Dock Icon)
                            VStack(alignment: .leading, spacing: 3) {
                                Toggle("Run in Background (Hide Dock Icon)", isOn: Binding(
                                    get: { manager.runAsMenuBarOnly },
                                    set: { manager.setRunAsMenuBarOnly($0) }
                                ))
                                .font(.subheadline)
                                Text("Hides the Dock icon so the app runs purely in the Menu Bar. The Curve Editor can still be opened anytime from the Menu Bar.")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }

                            Divider()

                            // Start Minimized
                            VStack(alignment: .leading, spacing: 3) {
                                Toggle("Start Minimized / Silent Launch", isOn: Binding(
                                    get: { manager.startMinimized },
                                    set: { manager.setStartMinimized($0) }
                                ))
                                .font(.subheadline)
                                Text("When launching on login or startup, only the Menu Bar monitor appears without showing the large editor window.")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }

                            Divider()

                            // Installation Status & Move to /Applications
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Application Location:")
                                        .font(.subheadline)
                                    Text(manager.isInstalledInApplications ? "Installed in /Applications" : "Running from \(Bundle.main.bundleURL.lastPathComponent)")
                                        .font(.caption)
                                        .foregroundColor(manager.isInstalledInApplications ? .green : .secondary)
                                }
                                Spacer()
                                if !manager.isInstalledInApplications {
                                    Button("Install to /Applications") {
                                        manager.installToApplications()
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                } else {
                                    Label("Installed", systemImage: "checkmark.circle.fill")
                                        .foregroundColor(.green)
                                        .font(.caption)
                                }
                            }
                        }
                        .padding(8)
                    }

                    // Privileged Helper Section
                    GroupBox(label: Label("Privileged Hardware Control", systemImage: "lock.shield")) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Status:")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                Spacer()
                                if manager.hasHardwareControl {
                                    HStack(spacing: 4) {
                                        Circle().fill(Color.green).frame(width: 8, height: 8)
                                        Text(manager.isDirectRoot ? "Direct Root" : "Privileged Helper Connected")
                                            .font(.caption)
                                            .fontWeight(.semibold)
                                            .foregroundColor(.green)
                                    }
                                } else {
                                    HStack(spacing: 4) {
                                        Circle().fill(Color.orange).frame(width: 8, height: 8)
                                        Text("Helper Inactive (Monitor Mode)")
                                            .font(.caption)
                                            .fontWeight(.semibold)
                                            .foregroundColor(.orange)
                                    }
                                }
                            }

                            if !manager.hasHardwareControl {
                                Button(action: { manager.installPrivilegedHelper() }) {
                                    Label("Install / Activate Helper Tool", systemImage: "arrow.down.circle.fill")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }
                        }
                        .padding(8)
                    }

                    // Hardware Architecture Info
                    GroupBox(label: Label("Hardware & Substrate Diagnostics", systemImage: "info.circle")) {
                        VStack(alignment: .leading, spacing: 8) {
                            InfoRow(title: "App Version", value: AppVersionInfo.formattedVersion)
                            InfoRow(title: "Architecture", value: "Apple Silicon (arm64)")
                            InfoRow(title: "SMC Substrate", value: "AppleSMC (IOKit direct, 80-byte param struct)")
                            InfoRow(title: "Control Handshake", value: "Apple Silicon SMC (F0md manual mode + F0Tg target)")
                            InfoRow(title: "Thermal Sensors", value: "\(sensors_get_count()) active IOHID sensors")
                            InfoRow(title: "Fan Count", value: "\(manager.fans.count) controllable hardware fans")
                        }
                        .padding(8)
                    }

                    // About Section
                    GroupBox(label: Label("About Fan Control", systemImage: "fanblades.fill")) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 12) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 12)
                                        .fill(
                                            LinearGradient(
                                                colors: [.cyan.opacity(0.25), .blue.opacity(0.35)],
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            )
                                        )
                                        .frame(width: 46, height: 46)
                                    Image(systemName: "fanblades.fill")
                                        .font(.system(size: 24, weight: .semibold))
                                        .foregroundColor(.accentColor)
                                }

                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 8) {
                                        Text("Mac Fan Speed Curve Controller")
                                            .font(.subheadline)
                                            .fontWeight(.bold)
                                            .foregroundColor(.primary)

                                        Text(AppVersionInfo.formattedVersion)
                                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                            .foregroundColor(.accentColor)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                                    }

                                    Text("Native Apple Silicon Thermal & Acoustic Fan Curve Engine for macOS")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                            }

                            Divider()

                            VStack(alignment: .leading, spacing: 4) {
                                Text("• Direct AppleSMC & IOHID telemetry for CPU Cores, GPU Die, Battery, and NAND Storage.")
                                Text("• Monotone Catmull-Rom spline fan curves with hysteresis deadband and acoustic slew-rate limiting.")
                                Text("• Low-power adaptive Menu Bar engine, independent Left/Right fan control, and Clamshell sleep safety.")
                            }
                            .font(.caption)
                            .foregroundColor(.secondary)

                            Divider()

                            HStack {
                                Text("Built natively with Swift, SwiftUI, AppKit & IOKit")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                Spacer()
                                Text("© 2026 Fan Control for macOS")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                        }
                        .padding(8)
                    }
                }
            }
        }
        .padding(24)
        .frame(width: 580, height: 640)
    }
}

public enum AppVersionInfo {
    public static var shortVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.9.1"
    }

    public static var buildNumber: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "11"
    }

    public static var formattedVersion: String {
        "v\(shortVersion) (Build \(buildNumber))"
    }
}

public struct AboutSheetView: View {
    @ObservedObject var manager: FanManager
    public var onDismiss: () -> Void

    public init(manager: FanManager, onDismiss: @escaping () -> Void) {
        self.manager = manager
        self.onDismiss = onDismiss
    }

    public var body: some View {
        VStack(spacing: 16) {
            // App Emblem & Title
            VStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 18)
                        .fill(
                            LinearGradient(
                                colors: [.cyan.opacity(0.25), .blue.opacity(0.35)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 68, height: 68)
                        .overlay(
                            RoundedRectangle(cornerRadius: 18)
                                .stroke(Color.accentColor.opacity(0.35), lineWidth: 1)
                        )

                    Image(systemName: "fanblades.fill")
                        .font(.system(size: 36, weight: .bold))
                        .foregroundColor(.accentColor)
                }

                VStack(spacing: 4) {
                    Text("Mac Fan Speed Curve Controller")
                        .font(.title3)
                        .fontWeight(.bold)
                        .foregroundColor(.primary)

                    Text("Version \(AppVersionInfo.shortVersion) (Build \(AppVersionInfo.buildNumber))")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundColor(.accentColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                }

                Text("Precision thermal telemetry and custom acoustic fan curve controller engineered specifically for Apple Silicon Macs.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
            }

            Divider()

            // Capabilities & Hardware Summary
            VStack(alignment: .leading, spacing: 8) {
                InfoRow(title: "Architecture", value: "Apple Silicon (arm64)")
                InfoRow(title: "SMC Interface", value: "AppleSMC Direct (F0md + F0Tg)")
                InfoRow(title: "Menu Bar Rendering", value: manager.menuBarAnimationMode.shortName + " (Pre-Rasterized 2x)")
                InfoRow(title: "Active Sensors", value: "\(sensors_get_count()) IOHID + SMC Die Sensors")
                InfoRow(title: "Hardware Fans", value: "\(manager.fans.count) Controllable Fans")
                InfoRow(title: "Control Privilege", value: manager.hasHardwareControl ? "Active (Helper Connected)" : "Monitor Mode")
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.primary.opacity(0.04))
            )

            Spacer(minLength: 0)

            HStack {
                Text("© 2026 Fan Control for macOS")
                    .font(.caption2)
                    .foregroundColor(.secondary)

                Spacer()

                Button("Done") {
                    onDismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(22)
        .frame(width: 380, height: 390)
    }
}

private struct MenuBarLayoutPreviewBadge: View {
    let layout: MenuBarLayoutStyle
    @ObservedObject var manager: FanManager

    private var sampleTempText: String {
        let t = manager.currentDisplayIntTemp
        return "\(t)\(manager.tempUnitSymbol)"
    }

    // Use live fan load when spinning, otherwise a vivid 62% (or 48%/74% split) demo so gauges are clearly visible
    private var leftLoad: Double {
        if let f0 = manager.fans.first, f0.currentRPM >= 100.0 {
            return max(0.08, min(1.0, f0.percentage / 100.0))
        }
        return 0.55
    }

    private var rightLoad: Double {
        if manager.fans.count >= 2, manager.fans[1].currentRPM >= 100.0 {
            return max(0.08, min(1.0, manager.fans[1].percentage / 100.0))
        }
        return 0.78
    }

    private var avgLoad: Double {
        if !manager.fans.isEmpty, manager.fans.contains(where: { $0.currentRPM >= 100.0 }) {
            let avg = manager.fans.map(\.percentage).reduce(0, +) / Double(manager.fans.count)
            return max(0.08, min(1.0, avg / 100.0))
        }
        return 0.62
    }

    private var sampleLeftRPM: Int {
        if let f0 = manager.fans.first, f0.displayRPM > 0 { return f0.displayRPM }
        return 4215
    }

    private var sampleRightRPM: Int {
        if manager.fans.count >= 2, manager.fans[1].displayRPM > 0 { return manager.fans[1].displayRPM }
        return sampleLeftRPM
    }

    var body: some View {
        HStack(spacing: 4) {
            previewContent
        }
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.24, green: 0.32, blue: 0.42),
                            Color(red: 0.28, green: 0.36, blue: 0.46)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.white.opacity(0.18), lineWidth: 0.75)
                )
        )
        .fixedSize()
    }

    @ViewBuilder
    private var previewContent: some View {
        switch layout {
        case .tempOverBar:
            MiniFanBladeGlyph(size: 13)
            VStack(alignment: .leading, spacing: 1.5) {
                Text(sampleTempText)
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundColor(.white)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.28))
                        .frame(width: 26, height: 2.5)
                    Capsule()
                        .fill(Color.white)
                        .frame(width: max(4, 26 * avgLoad), height: 2.5)
                }
            }

        case .speedRingTemp:
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.28), lineWidth: 1.7)
                    .frame(width: 15, height: 15)
                Circle()
                    .trim(from: 0, to: avgLoad)
                    .stroke(Color.white, style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 15, height: 15)
                MiniFanBladeGlyph(size: 9)
            }
            Text(sampleTempText)
                .font(.system(size: 11.5, weight: .regular).monospacedDigit())
                .foregroundColor(.white)

        case .speedArcTemp:
            ZStack {
                Circle()
                    .trim(from: 0, to: 250.0 / 360.0)
                    .stroke(Color.white.opacity(0.28), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                    .rotationEffect(.degrees(145))
                    .frame(width: 15, height: 15)
                Circle()
                    .trim(from: 0, to: (250.0 / 360.0) * avgLoad)
                    .stroke(Color.white, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                    .rotationEffect(.degrees(145))
                    .frame(width: 15, height: 15)
                MiniFanBladeGlyph(size: 8.5)
            }
            Text(sampleTempText)
                .font(.system(size: 11.5, weight: .regular).monospacedDigit())
                .foregroundColor(.white)

        case .dualBarsTemp:
            HStack(alignment: .bottom, spacing: 2.5) {
                ForEach(0..<2, id: \.self) { idx in
                    let pct = (idx == 0) ? leftLoad : rightLoad
                    ZStack(alignment: .bottom) {
                        Capsule()
                            .fill(Color.white.opacity(0.28))
                            .frame(width: 3.2, height: 13)
                        Capsule()
                            .fill(Color.white)
                            .frame(width: 3.2, height: max(3, 13 * pct))
                    }
                }
            }
            Text(sampleTempText)
                .font(.system(size: 11.5, weight: .regular).monospacedDigit())
                .foregroundColor(.white)

        case .speedStepsTemp:
            let litCount = min(4, max(1, Int(ceil(avgLoad * 4.0))))
            HStack(alignment: .bottom, spacing: 1.8) {
                ForEach(0..<4, id: \.self) { idx in
                    let heights: [CGFloat] = [4, 7, 10, 13]
                    Capsule()
                        .fill(Color.white.opacity(idx < litCount ? 1.0 : 0.28))
                        .frame(width: 2.5, height: heights[idx])
                }
            }
            Text(sampleTempText)
                .font(.system(size: 11.5, weight: .regular).monospacedDigit())
                .foregroundColor(.white)

        case .stackedDual:
            MiniFanBladeGlyph(size: 13)
            VStack(alignment: .leading, spacing: -1) {
                Text("\(String(sampleLeftRPM)) rpm")
                    .font(.system(size: 7.5, weight: .regular).monospacedDigit())
                    .foregroundColor(.white)
                Text("\(String(sampleRightRPM)) rpm")
                    .font(.system(size: 7.5, weight: .regular).monospacedDigit())
                    .foregroundColor(.white)
            }
            Text(sampleTempText)
                .font(.system(size: 11, weight: .regular).monospacedDigit())
                .foregroundColor(.white)

        case .singleLineAvg:
            MiniFanBladeGlyph(size: 13)
            Text("\(sampleTempText) • \(String(sampleLeftRPM))")
                .font(.system(size: 10.5, weight: .regular).monospacedDigit())
                .foregroundColor(.white)

        case .singleLineDual:
            MiniFanBladeGlyph(size: 13)
            Text("\(String(sampleLeftRPM))/\(String(sampleRightRPM)) • \(sampleTempText)")
                .font(.system(size: 9.5, weight: .regular).monospacedDigit())
                .foregroundColor(.white)

        case .tempOnly:
            MiniFanBladeGlyph(size: 13)
            Text(sampleTempText)
                .font(.system(size: 11.5, weight: .regular).monospacedDigit())
                .foregroundColor(.white)

        case .rpmOnly:
            MiniFanBladeGlyph(size: 13)
            Text("\(String(sampleLeftRPM)) RPM")
                .font(.system(size: 10.5, weight: .regular).monospacedDigit())
                .foregroundColor(.white)

        case .iconOnly:
            MiniFanBladeGlyph(size: 14)
        }
    }
}

private struct MiniFanBladeGlyph: View {
    let size: CGFloat

    private static let cachedFanIcon: NSImage = {
        let logical = NSSize(width: 16, height: 16)
        let scale = 2
        let px = Int(logical.width) * scale
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: px,
            height: px,
            bitsPerComponent: 8,
            bytesPerRow: px * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return NSImage(size: logical)
        }
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        ctx.translateBy(x: logical.width / 2.0, y: logical.height / 2.0)
        ctx.rotate(by: -0.25)

        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: -2.0, y: -2.0, width: 4.0, height: 4.0))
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
        if let cg = ctx.makeImage() {
            return NSImage(cgImage: cg, size: logical)
        }
        return NSImage(size: logical)
    }()

    var body: some View {
        Image(nsImage: Self.cachedFanIcon)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
    }
}

private struct InfoRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack {
            Text(title)
                .font(.caption)
                .foregroundColor(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundColor(.primary)
        }
    }
}
