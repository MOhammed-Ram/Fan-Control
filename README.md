<div align="center">
  <img src="docs/assets/icon.png" alt="Fan Control for macOS Apple Silicon app icon" width="96" height="96" />
  <h1>Fan Control for macOS</h1>
  <p><strong>A free, open-source macOS fan speed curve controller and thermal monitor for Apple Silicon (M1–M4+) &amp; Intel Macs.</strong></p>
  <p>Native SwiftUI, AppKit, and direct <code>AppleSMC</code> hardware control — custom spline fan curves, real-time CPU &amp; GPU die telemetry, an ultra-low-power Menu Bar companion, and a standalone CLI.</p>

  <p>
    <a href="https://github.com/MOhammed-Ram/Fan-Control/releases/latest">
      <img src="https://img.shields.io/github/v/release/MOhammed-Ram/Fan-Control?style=flat-square&color=0A84FF&label=Download" alt="Latest Release" />
    </a>
    <img src="https://img.shields.io/badge/macOS-13%2B%20Apple%20Silicon%20%26%20Intel-1D1D1F?style=flat-square&logo=apple&logoColor=white" alt="macOS 13+ Apple Silicon and Intel" />
    <img src="https://img.shields.io/badge/Swift%20%C2%B7%20SwiftUI%20%C2%B7%20IOKit-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift SwiftUI IOKit" />
    <img src="https://img.shields.io/badge/Energy-Ultra--Low%20CPU-30D158?style=flat-square" alt="Ultra-Low CPU Energy Impact" />
    <a href="LICENSE">
      <img src="https://img.shields.io/github/license/MOhammed-Ram/Fan-Control?style=flat-square&color=6E6E73" alt="MIT License" />
    </a>
  </p>

  <p>
    <a href="https://github.com/MOhammed-Ram/Fan-Control/releases/latest"><strong>Download v1.9.0 (.pkg / .dmg)</strong></a>
    &nbsp;&middot;&nbsp;
    <a href="https://mohammed-ram.github.io/Fan-Control/"><strong>Website</strong></a>
    &nbsp;&middot;&nbsp;
    <a href="#visual-tour"><strong>Screenshots</strong></a>
    &nbsp;&middot;&nbsp;
    <a href="#features"><strong>Features</strong></a>
    &nbsp;&middot;&nbsp;
    <a href="#cli"><strong>CLI</strong></a>
    &nbsp;&middot;&nbsp;
    <a href="#build-from-source"><strong>Build from Source</strong></a>
  </p>
</div>

<br />

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/hero-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="docs/assets/hero-light.png" />
    <img src="docs/assets/hero-dark.png" alt="Fan Control for macOS dark and light mode interface showing Apple Silicon SoC CPU and GPU die temperatures, dual fan gauges, and interactive fan speed curve editor" width="92%" />
  </picture>
</p>

---

## Why Fan Control?

macOS lets MacBook Pro and Mac Studio chips climb past 90°C before ramping fans aggressively — causing thermal throttling during builds, local AI inference, 3D renders, and gaming. **Fan Control** is a **100% free, open-source alternative to paid Mac fan controllers** written natively in **Swift, SwiftUI, AppKit, and C/IOKit** with zero Electron overhead and strict hardware failsafes.

| | Highlights |
| --- | --- |
| **Interactive Spline Fan Curves** | Drag control points across 30°C–100°C with monotone Catmull-Rom interpolation, hysteresis deadband, acoustic slew-rate limiting, and JSON profile import/export. |
| **Apple Silicon CPU & GPU Die Sensors** | Direct single-pass `AppleSMC` & `IOHID` telemetry for **CPU Core Average**, **Peak Die**, **GPU Die**, **Battery**, and **NAND SSD** — drive curves by CPU, GPU, or `Max(CPU, GPU)`. |
| **Independent Dual-Fan Control** | Synchronize both fans or split **Left Fan (CPU)** and **Right Fan (GPU)** with independent curves and manual RPM sliders on MacBook Pro systems. |
| **Ultra-Low-Power Menu Bar Engine** | Pre-rasterized 2× Retina icon with **Static** (0 wakeups/sec), **Eco** (15 FPS on AC, auto-pauses on Battery/Low Power Mode/0 RPM), and **Smooth** modes; closed windows detach completely for near-zero CPU. |
| **Hardware-First Safety Watchdogs** | 6-second monotonic helper watchdog (0 wakeups/sec when idle), 100°C emergency 100% ramp cutoff, and automatic **Clamshell & Sleep** handoff back to macOS firmware. |

---

## Visual Tour

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/assets/manual-split.png" alt="Fan Control independent Left CPU and Right GPU manual fan speed sliders in dark mode" />
      <p align="center"><strong>Independent Left / Right Fan Control</strong><br />Unlink dual fans for dedicated CPU &amp; GPU cooling in both Manual Fixed and Curve Control modes.</p>
    </td>
    <td width="50%" valign="top">
      <img src="docs/assets/hero-light.png" alt="Fan Control native macOS light mode dashboard with real-time gauges and thermal curve" />
      <p align="center"><strong>Native macOS Light &amp; Dark Appearance</strong><br />Crisp SwiftUI telemetry gauges, live operating puck, and instant preset switching (Silent, Balanced, Performance, Custom).</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top" align="center">
      <img src="docs/assets/popover-dark.png" alt="Fan Control interactive macOS menu bar popover with live CPU GPU temps, fan RPMs, and quick mode toggles" width="76%" />
      <p align="center"><strong>Interactive Menu Bar Popover</strong><br />Switch temperature source (Avg, Peak, GPU), toggle control modes, and change presets without opening the main window.</p>
    </td>
    <td width="50%" valign="top" align="center">
      <img src="docs/assets/preferences-dark.png" alt="Fan Control Preferences and Thermal Safety Guards window showing overheat cutoff and hysteresis deadband" width="94%" />
      <p align="center"><strong>Safety Guards &amp; Energy Controls</strong><br />Configure emergency overheat threshold, hysteresis deadband, battery vs. AC auto-switching, and Menu Bar animation cadence.</p>
    </td>
  </tr>
</table>

---

## Download & Install

### Ready-to-Use macOS Installers (`macOS 13+`, Apple Silicon & Intel)

Grab the latest signed release from [**GitHub Releases**](https://github.com/MOhammed-Ram/Fan-Control/releases/latest) *(or directly from [`build/dist/`](build/dist/))* :

1. **`FanControl-Installer.pkg`** *(Recommended — One-Click Setup)*
   - Installs `FanControl.app` into `/Applications`, sets up the privileged `com.fancontrol.helper` SMC daemon, and launches the Menu Bar monitor immediately.
2. **`FanControl.dmg`** *(Disk Image)*
   - Drag `FanControl.app` into `Applications` (also includes `FanControl-Installer.pkg`). Click **Enable Control** inside the app to authorize hardware writes.
3. **`FanControl.zip`** *(Portable Archive)* + **`SHA256SUMS.txt`** *(Verification Checksums)*

> **First-launch Gatekeeper note:** Signed with an Apple Development certificate (`Hardened Runtime` + trusted timestamp; not Apple-notarized with a paid Developer ID). If macOS quarantines a download on a different Mac, run once after copying to `/Applications`:
> ```bash
> xattr -cr /Applications/FanControl.app
> ```

---

## Features

- **Interactive Fan Speed Curve Canvas**:
  - Monotone Catmull-Rom spline interpolation (zero overshoot/undershoot) across `30°C–100°C`.
  - Click anywhere to add nodes, drag or nudge with Arrow keys (`←` `→` `↑` `↓`), press `Delete` to remove, and Import/Export custom curves as JSON.
  - Real-time **Live Operating Puck** tracking current temperature, target percentage, and commanded RPM.
- **Complete SoC Thermal Telemetry**:
  - **CPU Core Average**, **Peak CPU Die**, **GPU Die**, **Battery**, and **NAND SSD** temperatures in `°C` or `°F`.
  - macOS Thermal Pressure indicator (`Nominal`, `Fair`, `Serious`, `Critical`) and 30-sample temperature sparkline.
- **4 Operating Modes & 4 Curve Presets**:
  - Modes: `macOS Auto` (strict zero-interference firmware mode), `Curve Control`, `Manual Fixed`, and one-click `100% Turbo`.
  - Presets: `Silent`, `Balanced`, `Performance`, and `Custom` — with optional **automatic Battery vs. AC Power Adapter switching**.
- **Low-Power Menu Bar Companion**:
  - **11 selectable layouts** — 5 ultra-compact RPM-indicator-only styles (**Fan + Temp over Micro Bar**, **Speed-Ring Fan**, **Speedometer Arc Fan**, **Dual-Fan Micro-Bars**, **Ascending Speed Bars**) plus full numeric & minimal layouts (Stacked Dual, Single Line Avg/Dual, Temp Only, RPM Only, Icon Only).
  - Adaptive polling (`1.0s` UI open → `1.5s` background curve → `2.5s` background auto → `5.0s` sleep) with macOS timer coalescing and zero background SwiftUI view trees.
- **Defense-in-Depth Safety**:
  - **100°C Emergency Overheat Cutoff** (configurable `90°C–105°C`) with optional macOS alert notifications.
  - **6-Second Monotonic Helper Watchdog**: If the GUI crashes or stalls, the privileged daemon restores `macOS Auto` automatically; sleeps with `0 wakeups/sec` when idle.
  - **Clamshell & Sleep Protection**: Automatically yields fan control to macOS firmware when the lid closes (without an awake external display) or the system sleeps.
  - **Hardened IPC**: Privileged UNIX socket (`/var/run/fancontrol_helper.sock`, `0o660 root:staff`) with `getpeereid` credential verification, `SO_NOSIGPIPE`, and async-signal-safe shutdown.

---

<a id="cli"></a>
## Command Line Interface (`fan-curve-ctl`)

Fan Control ships with a fast native CLI (`build/bin/fan-curve-ctl`) for scripts, SSH sessions, and terminal monitoring:

```bash
# Show live CPU/GPU/Battery/SSD temperatures, fan RPMs, and privilege status
./build/bin/fan-curve-ctl status

# Interactive real-time terminal monitor with ASCII RPM bars
./build/bin/fan-curve-ctl monitor

# Run a fan curve profile in the terminal (silent | balanced | performance)
./build/bin/fan-curve-ctl curve balanced

# Set fixed fan speed (use --hold to keep alive past the 6s safety watchdog)
./build/bin/fan-curve-ctl set 4200 --hold
./build/bin/fan-curve-ctl set 3600 --fan 0 --hold

# Engage 100% emergency turbo or restore macOS automatic firmware control
./build/bin/fan-curve-ctl turbo --hold
./build/bin/fan-curve-ctl auto
```

---

## Architecture & Hardware Interface

1. **Unprivileged Telemetry (`IOHID` + `AppleSMC`)**: Reads Apple Silicon on-die CPU & GPU sensors (`Tp*`/`Tg*` in a single locked pass) plus battery gas gauge and NAND storage sensors via `IOHIDEventSystemClient` — no root privileges required for monitoring.
2. **Privileged Helper Daemon (`com.fancontrol.helper`)**: Minimal root `launchd` daemon communicating over `/var/run/fancontrol_helper.sock` (`root:staff 0660`, verified via `getpeereid`). Writes `F0md`/`F1md` (forced manual mode) and `F0Tg`/`F1Tg` (target RPM) directly to `AppleSMC` and restores `auto` cleanly on exit, sleep, lid close, or watchdog timeout.
3. **Zero Third-Party Dependencies**: Compiled directly with `clang` and `swiftc` against macOS system frameworks (`SwiftUI`, `AppKit`, `IOKit`, `Foundation`, `ServiceManagement`).

---

## Build from Source

Requires **macOS 13+** and **Xcode Command Line Tools** (`swiftc`, `clang`).

```bash
git clone https://github.com/MOhammed-Ram/Fan-Control.git
cd Fan-Control

# Run the 130-assertion unit test suite
make test-unit

# Build FanControl.app, fan-control-helper, and fan-curve-ctl (auto-signs via Keychain if available)
make build

# Build all installers (.pkg, .dmg, .zip, SHA256SUMS.txt)
./Scripts/package.sh

# Launch the app
open build/FanControl.app
```

Optional CLI helper install/uninstall:
```bash
sudo ./Scripts/install-helper.sh
sudo ./Scripts/uninstall-helper.sh
```

---

## FAQ

<details>
<summary><strong>Which Macs are supported?</strong></summary>
<p>All Macs running macOS 13 Ventura or newer with controllable hardware fans — including Apple Silicon MacBook Pro (M1, M2, M3, M4, Pro/Max), Mac Studio, Mac mini, and iMac, as well as Intel Macs. Fanless Macs (MacBook Air) run in full temperature monitoring mode.</p>
</details>

<details>
<summary><strong>Is it safe to override MacBook fan speeds?</strong></summary>
<p>Yes. Fan Control enforces hardware min/max RPM bounds, triggers a 100% emergency ramp if sustained SoC temperature hits your critical threshold (default 100°C), hands control back to macOS on sleep/clamshell close, and includes a 6-second monotonic daemon watchdog that automatically reverts to macOS firmware control if the app ever crashes or quits.</p>
</details>

<details>
<summary><strong>How does it keep CPU &amp; battery usage so low?</strong></summary>
<p>When windows are closed, SwiftUI views are completely detached from memory. The Menu Bar uses pre-rasterized 2× Retina bitmaps, defaults to <strong>Eco</strong> mode (pausing icon animation to 0 wakeups/sec on battery, Low Power Mode, or 0 RPM), coalesces polling timers, caches AppleSMC metadata, and sleeps the root helper daemon with zero idle wakeups in Auto mode.</p>
</details>

---

## License

Open-source software licensed under the [MIT License](LICENSE).
