// Audio Bubble: a tiny always-on-top overlay that shows the current
// audio output and input devices, lets you switch them with one click,
// shows output volume and (opt-in) a live mic level meter.
import AppKit
import SwiftUI
import CoreAudio
import AVFoundation
import ServiceManagement

// MARK: - Model

final class AudioModel: ObservableObject {
    @Published var devices: [AudioDevice] = []
    @Published var outputID: AudioDeviceID = 0
    @Published var inputID: AudioDeviceID = 0
    @Published var outVolume: Float? = nil
    @Published var outMuted = false
    @Published var outVolumeWritable = false
    @Published var controlError: String?
    @Published var meterStatus = ""
    private var inputChannels = 0
    @Published var inVolume: Float? = nil
    @Published var outRate: Double = 0
    @Published var inRate: Double = 0
    @Published var micLevel: Float = 0      // 0...1, smoothed
    @Published var micPeak: Float = 0
    @Published var meterOn = false {
        didSet {
            guard !previewOnly else { return }
            guard meterOn != oldValue else { return }
            UserDefaults.standard.set(meterOn, forKey: "meterOn")
            if meterOn { permissionRequested = false }
            recovery.setEnabled(meterOn, now: now)
            stopEngine()
            if meterOn { checkMeter() } else { meterStatus = "" }
        }
    }

    private let previewOnly: Bool
    private let queue = DispatchQueue.main
    private var engine: InputQueueCapture?
    private var timer: Timer?
    private var recovery = MeterRecovery()
    private let samples = MeterSamples()
    private var meterTimer: Timer?
    private var hardwareListener: AudioObjectPropertyListenerBlock?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var permissionRequestPending = false
    private var permissionRequested = false
    private var sleeping = false
    private var lastDiagnostic: TimeInterval = 0
    private let diagnostics = CommandLine.arguments.contains("--meter-diagnostics")
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private let selectors: [AudioObjectPropertySelector] = [
        kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice,
        kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDefaultSystemOutputDevice
    ]

    var outputs: [AudioDevice] { devices.filter(\.hasOutput) }
    var inputs: [AudioDevice] { devices.filter(\.hasInput) }
    var outputName: String { devices.first { $0.id == outputID }?.name ?? CA.name(outputID) }
    var inputName: String { devices.first { $0.id == inputID }?.name ?? CA.name(inputID) }

    init(restoreMeter: Bool = true, previewOnly: Bool = false) {
        self.previewOnly = previewOnly
        guard !previewOnly else { return } // Synthetic UI rendering: no device reads, capture or preferences.
        refresh()
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            // Update labels for every device event. Only input changes affect capture.
            self.refresh()
        }
        hardwareListener = listener
        for sel in selectors {
            var a = CA.addr(sel)
            AudioObjectAddPropertyListenerBlock(CA.system, &a, queue, listener)
        }
        timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.refresh()
            self?.checkMeter()
        }
        RunLoop.main.add(timer!, forMode: .common)
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(center.addObserver(forName: NSWorkspace.willSleepNotification,
                                                      object: nil, queue: .main) { [weak self] _ in
            self?.sleeping = true
            self?.stopEngine()
            self?.recovery.routeChanged(now: self?.now ?? 0)
        })
        workspaceObservers.append(center.addObserver(forName: NSWorkspace.didWakeNotification,
                                                      object: nil, queue: .main) { [weak self] _ in
            self?.sleeping = false
            self?.refresh()
            self?.recoverMeter()
        })
        if restoreMeter && UserDefaults.standard.bool(forKey: "meterOn") {
            DispatchQueue.main.async { [weak self] in self?.meterOn = true }
        }
    }

    deinit {
        timer?.invalidate()
        stopEngine()
        if let listener = hardwareListener {
            for sel in selectors {
                var a = CA.addr(sel)
                AudioObjectRemovePropertyListenerBlock(CA.system, &a, queue, listener)
            }
        }
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }

    func shutdown() {
        timer?.invalidate()
        stopEngine()
    }

    func refresh() {
        let newDevices = CA.allDevices()
        let inventoryChanged = newDevices != devices
        if inventoryChanged { devices = newDevices }
        let newIn = CA.defaultDevice(input: true)
        let newOut = CA.defaultDevice(input: false)
        let newInRate = CA.sampleRate(newIn)
        let newOutRate = CA.sampleRate(newOut)
        let newInChannels = CA.channels(newIn, kAudioDevicePropertyScopeInput)
        let changed = recovery.observeInput(MeterInputRoute(id: newIn, uid: CA.uid(newIn),
            sampleRate: newInRate, channels: newInChannels), now: now)
        inputChannels = newInChannels
        outputID = newOut
        inputID = newIn
        outRate = newOutRate
        inRate = newInRate
        refreshVolumes()
        if changed { recoverMeter() }
    }

    func refreshVolumes() {
        let writable = !CA.writableVolumeElements(outputID, input: false).isEmpty
        if writable != outVolumeWritable { outVolumeWritable = writable }
        let v = CA.volume(outputID, input: false)
        if v != outVolume { outVolume = v }
        let m = CA.isMuted(outputID, input: false)
        if m != outMuted { outMuted = m }
        let iv = CA.volume(inputID, input: true)
        if iv != inVolume { inVolume = iv }
    }

    func pickOutput(_ d: AudioDevice) { controlError = CA.setDefault(d.id, input: false, expectedUID: d.uid); refresh() }
    func pickInput(_ d: AudioDevice) {
        controlError = CA.setDefault(d.id, input: true, expectedUID: d.uid)
        refresh()
        if controlError == nil { recovery.userSelectedInput(now: now) }
    }
    func setOutVolume(_ v: Float) {
        guard outVolumeWritable else { return }
        controlError = CA.setVolume(outputID, input: false, v) ? nil : "Volume could not be changed."
        refreshVolumes()
    }

    // Never changes device selection, gain or mute, and never writes captured audio.
    private func recoverMeter() {
        guard meterOn else { return }
        stopEngine()
        recovery.routeChanged(now: now)
        meterStatus = recovery.isPaused ? "waiting for input" : "reconnecting"
    }

    private func checkMeter() {
        guard meterOn, !sleeping else { return }
        let permission = AVCaptureDevice.authorizationStatus(for: .audio)
        guard permission == .authorized else {
            meterStatus = permission == .notDetermined ? "allow microphone" : "mic access needed"
            if engine != nil { stopEngine(); recovery.routeChanged(now: now) }
            if permission == .notDetermined && !permissionRequestPending && !permissionRequested {
                permissionRequestPending = true
                permissionRequested = true
                AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
                    DispatchQueue.main.async { [weak self] in
                        guard let self else { return }
                        self.permissionRequestPending = false
                        // Recheck current intent/permission; a delayed grant must not restart an off meter.
                        self.checkMeter()
                    }
                }
            }
            return // Denied/restricted: no capture and no repeated permission prompt.
        }
        let health = samples.read()
        if health.lastBuffer.map({ now - $0 < 3 }) == true { meterStatus = "" }
        let wasPaused = recovery.isPaused
        switch recovery.action(now: now, permitted: true, running: engine?.isRunning ?? false,
                               lastBuffer: health.lastBuffer, inputReady: inputID != 0 && inputChannels > 0 && inRate > 0) {
        case .none: break
        case .start: startEngine()
        case .recover:
            NSLog("Audio Bubble meter: capture stopped or callbacks stalled; retrying")
            stopEngine()
            recovery.didFail(now: now)
            meterStatus = "reconnecting"
        }
        if recovery.isPaused {
            if engine != nil { stopEngine() }
            meterStatus = "waiting for input"
            if !wasPaused { NSLog("Audio Bubble meter: input unstable; backing off before an automatic retry") }
        }
        if diagnostics && now - lastDiagnostic >= 15 {
            lastDiagnostic = now
            NSLog("Audio Bubble meter status: build=%@ enabled=%d running=%d input=%@ buffers=%llu fresh=%d signal=%d",
                  Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?",
                  meterOn ? 1 : 0, engine?.isRunning == true ? 1 : 0, inputName,
                  health.count, health.lastBuffer.map { now - $0 < 3 } == true ? 1 : 0,
                  health.sawSignal ? 1 : 0)
        }
    }

    private func startEngine() {
        guard meterOn, !sleeping, engine == nil,
              AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return }
        // Bluetooth may be listed before its stream is usable. Retry without choosing a fallback device.
        meterStatus = "connecting"
        let id = CA.defaultDevice(input: true)
        guard id != 0, CA.channels(id, kAudioDevicePropertyScopeInput) > 0,
              CA.sampleRate(id) > 0 else { recovery.didFail(now: now); return }
        let e = InputQueueCapture()
        let token = samples.reset()
        engine = e
        do {
            try e.start(uid: CA.uid(id), sampleRate: CA.sampleRate(id),
                        channels: UInt32(CA.channels(id, kAudioDevicePropertyScopeInput)), samples: samples, token: token)
            recovery.didStart(now: now)
            meterTimer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.tickMeter() }
            RunLoop.main.add(meterTimer!, forMode: .common)
            NSLog("Audio Bubble meter: input-only capture started")
        } catch {
            NSLog("Audio Bubble meter: start failed (%@); retrying", String(describing: error))
            stopEngine()
            recovery.didFail(now: now)
        }
    }

    private func tickMeter() {
        let raw = samples.read(clearPeak: true).peak
        // Map to a dB-ish 0...1 scale (-60 dB ... 0 dB).
        let db = 20 * log10(max(raw, 0.000_001))
        let norm = max(0, min(1, (db + 60) / 60))
        micLevel = norm > micLevel ? norm : micLevel * 0.85 + norm * 0.15
        micPeak = norm > micPeak ? norm : max(0, micPeak - 0.01)
    }

    private func stopEngine() {
        meterTimer?.invalidate(); meterTimer = nil
        samples.reset()
        engine?.stop()
        engine = nil
        micLevel = 0; micPeak = 0
    }
}

// MARK: - UI

final class ClosureMenuItem: NSMenuItem {
    let handler: () -> Void
    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc func fire() { handler() }
}

struct LevelBar: View {
    var value: Float
    var peak: Float? = nil
    var tint: Color
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12))
                Capsule()
                    .fill(LinearGradient(colors: [tint, tint, value > 0.9 ? .red : tint],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(0, g.size.width * CGFloat(value)))
                if let p = peak, p > 0.01 {
                    Rectangle().fill(p > 0.95 ? Color.red : Color.white.opacity(0.85))
                        .frame(width: 2)
                        .offset(x: max(0, g.size.width * CGFloat(p) - 2))
                }
            }
        }
        .frame(height: 6)
    }
}

struct DeviceRow: View {
    let icon: String
    let tint: Color
    let name: String
    let detail: String
    let devices: [AudioDevice]
    let current: AudioDeviceID
    let pick: (AudioDevice) -> Void
    let iconTap: (() -> Void)?
    let iconHelp: String
    let bar: AnyView

    var body: some View {
        HStack(spacing: 8) {
            Button(action: { iconTap?() }) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(tint.opacity(0.18)))
            }
            .buttonStyle(.plain)
            .help(iconHelp)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Menu {
                        ForEach(devices) { d in
                            Button { pick(d) } label: {
                                if d.id == current { Label(d.name, systemImage: "checkmark") }
                                else { Text(d.name) }
                            }
                        }
                        if devices.isEmpty { Text("No devices available") }
                    } label: {
                        Text(name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .menuStyle(.borderlessButton)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(icon == "speaker.wave.2.fill" || icon == "speaker.slash.fill" ? "Output device" : "Input device")
                    .help("Click to switch")
                    Text(detail)
                        .font(.system(size: 9.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.70))
                        .fixedSize()
                }
                bar
            }
        }
    }
}

// A dedicated native drag surface works independently of SwiftUI controls below it.
struct PanelDragHandle: NSViewRepresentable {
    final class HandleView: NSView {
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    }
    func makeNSView(context: Context) -> HandleView {
        let view = HandleView()
        view.toolTip = "Drag to move Audio Bubble"
        return view
    }
    func updateNSView(_ view: HandleView, context: Context) {}
}

struct OverlayView: View {
    @ObservedObject var model: AudioModel

    func rate(_ r: Double) -> String { r > 0 ? String(format: "%g kHz", r / 1000) : "" }

    var body: some View {
        VStack(spacing: 9) {
            HStack(spacing: 6) {
                ZStack(alignment: .leading) {
                    PanelDragHandle()
                    HStack(spacing: 6) {
                        Image(systemName: "line.3.horizontal")
                        Text("Audio Bubble").fontWeight(.semibold)
                    }
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.72))
                    .allowsHitTesting(false)
                }
                .frame(height: 20)
                .accessibilityLabel("Move Audio Bubble")
                Button { NSApplication.shared.terminate(nil) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(0.78))
                        .frame(width: 22, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Quit Audio Bubble")
                .accessibilityLabel("Quit Audio Bubble")
            }
            DeviceRow(
                icon: model.outMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                tint: Color(red: 0.38, green: 0.85, blue: 0.62),
                name: model.outputName,
                detail: rate(model.outRate),
                devices: model.outputs,
                current: model.outputID,
                pick: model.pickOutput,
                iconTap: nil,
                iconHelp: "Output",
                bar: AnyView(VolumeBar(model: model))
            )
            DeviceRow(
                icon: model.meterOn ? "mic.fill" : "mic",
                tint: Color(red: 1.0, green: 0.62, blue: 0.30),
                name: model.inputName,
                detail: model.meterOn ? (model.meterStatus.isEmpty ? rate(model.inRate) : model.meterStatus) : "meter off",
                devices: model.inputs,
                current: model.inputID,
                pick: model.pickInput,
                iconTap: { model.meterOn.toggle() },
                iconHelp: model.meterStatus == "waiting for input" ? "Input unavailable or unstable. The meter will retry automatically." : (model.meterOn ? "Turn mic meter off" : "Turn mic meter on"),
                bar: AnyView(LevelBar(value: model.micLevel, peak: model.meterOn ? model.micPeak : nil,
                                      tint: Color(red: 1.0, green: 0.62, blue: 0.30))
                    .opacity(model.meterOn ? 1 : 0.35))
            )
        }
        .overlay(alignment: .bottom) {
            if let error = model.controlError {
                Text(error).font(.system(size: 9)).foregroundStyle(.orange)
                    .padding(4).background(Color.black.opacity(0.95))
                    .onTapGesture { model.controlError = nil }
                    .help("Click to dismiss")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(width: 260)
        .background(Color.black.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .preferredColorScheme(.dark)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.24), lineWidth: 1)
        )
    }
}

/// Output volume bar: drag or click to set volume.
struct VolumeBar: View {
    @ObservedObject var model: AudioModel
    var body: some View {
        GeometryReader { g in
            LevelBar(value: model.outMuted ? 0 : (model.outVolume ?? 1),
                     tint: Color(red: 0.38, green: 0.85, blue: 0.62))
                .opacity(model.outVolumeWritable ? 1 : 0.35)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    guard model.outVolumeWritable, g.size.width > 0 else { return }
                    model.setOutVolume(Float(v.location.x / g.size.width))
                })
        }
        .frame(height: 10)
        .help(model.outVolumeWritable ? "Drag to change volume" : "Use this device’s own volume control")
    }
}

// MARK: - Window

final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var panel: OverlayPanel!
    let model = AudioModel()
    private var screenObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ n: Notification) {
        let host = NSHostingView(rootView: OverlayView(model: model))
        host.frame.size = host.fittingSize

        panel = OverlayPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                             styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        panel.contentView = host
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.setFrameAutosaveName("AudioBubblePanel")
        if !panel.setFrameUsingName("AudioBubblePanel"), let s = NSScreen.main {
            let f = s.visibleFrame
            panel.setFrameOrigin(NSPoint(x: f.maxX - host.fittingSize.width - 16, y: f.maxY - host.fittingSize.height - 16))
        }
        // Keep the saved top edge, but fit new controls rather than restoring an obsolete height.
        let top = panel.frame.maxY
        panel.setContentSize(host.fittingSize)
        panel.setFrameOrigin(NSPoint(x: panel.frame.minX, y: top - panel.frame.height))
        keepPanelVisible()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.keepPanelVisible() }
        host.menu = makeMenu()
        panel.orderFrontRegardless()
    }

    private func keepPanelVisible() {
        panel.setFrame(PanelPlacement.visibleFrame(panel.frame, screens: NSScreen.screens.map(\.visibleFrame)), display: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.shutdown()
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
    }

    func makeMenu() -> NSMenu {
        let m = NSMenu()
        let credit = NSMenuItem(title: "Audio Bubble by Gio · Sculptasonic Free Toys", action: nil, keyEquivalent: "")
        credit.isEnabled = false
        m.addItem(credit)
        m.addItem(.separator())
        let login = NSMenuItem(title: "Open at Login", action: #selector(toggleLogin(_:)), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        m.addItem(login)
        let snd = NSMenuItem(title: "Sound Settings…", action: #selector(openSound), keyEquivalent: "")
        snd.target = self
        m.addItem(snd)
        let midi = NSMenuItem(title: "Audio MIDI Setup…", action: #selector(openAMS), keyEquivalent: "")
        midi.target = self
        m.addItem(midi)
        m.addItem(.separator())
        m.addItem(NSMenuItem(title: "Quit Audio Bubble", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        return m
    }

    @objc func toggleLogin(_ item: NSMenuItem) {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister(); item.state = .off }
            else { try SMAppService.mainApp.register(); item.state = .on }
        } catch { model.controlError = "Open at Login could not be changed." }
    }
    @objc func openSound() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension")!)
    }
    @objc func openAMS() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Audio MIDI Setup.app"))
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        panel.orderFrontRegardless(); return true
    }
}

// Self-check: `AudioBubble --snapshot out.png` renders the overlay to a PNG and exits.
if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
    let generic = CommandLine.arguments.contains("--generic-preview")
    let model = AudioModel(restoreMeter: false, previewOnly: generic)
    if generic {
        model.devices = [AudioDevice(id: 1, name: "MacBook Speakers", hasInput: false, hasOutput: true),
                         AudioDevice(id: 2, name: "Studio Microphone", hasInput: true, hasOutput: false)]
        model.outputID = 1; model.inputID = 2
        model.outRate = 48000; model.inRate = 48000
        model.outVolume = 0.65; model.outVolumeWritable = true
        model.meterOn = true
        let index = CommandLine.arguments.firstIndex(of: "--preview-level")
        let requested: Float = index.flatMap { $0 + 1 < CommandLine.arguments.count ? Float(CommandLine.arguments[$0 + 1]) : nil } ?? 0.55
        model.micLevel = requested.isFinite ? max(0, min(1, requested)) : 0
        model.micPeak = min(1, model.micLevel + 0.07)
    }
    MainActor.assumeIsolated {
        let content = VStack(spacing: 10) {
            OverlayView(model: model)
            if generic && CommandLine.arguments.contains("--preview-caption") {
                Text("SIMULATED · synthetic levels · no microphone")
                    .font(.system(size: 10, weight: .medium)).foregroundStyle(.white)
            }
        }.padding(20).background(Color.gray)
        // ImageRenderer omits AppKit-backed menus and drag handles. Render the actual hosting view.
        _ = NSApplication.shared
        let host = NSHostingView(rootView: content)
        let size = host.fittingSize
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -10000, y: -10000), size: size),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFront(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        host.layoutSubtreeIfNeeded()
        if let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2),
            pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) {
            bitmap.size = size
            host.cacheDisplay(in: host.bounds, to: bitmap)
            if let png = bitmap.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
            }
        }
        window.close()
        print("out:", model.outputName, model.outVolume ?? -1, "in:", model.inputName, "outputs:", model.outputs.count, "inputs:", model.inputs.count)
    }
    exit(0)
}

// Poll the real device inventory with capture disabled, without changing saved preferences.
if CommandLine.arguments.contains("--read-only-smoke") {
    let model = AudioModel(restoreMeter: false)
    print("readOnlySmoke pid=\(ProcessInfo.processInfo.processIdentifier) meterOn=\(model.meterOn)")
    fflush(stdout)
    RunLoop.main.run(until: Date().addingTimeInterval(8))
    print("readOnlySmoke complete meterOn=\(model.meterOn) level=\(model.micLevel) inputs=\(model.inputs.count) outputs=\(model.outputs.count)")
    exit(0)
}

// Read-only preflight. It never requests permission or creates an audio engine.
if CommandLine.arguments.contains("--permission-status") {
    print("microphoneAuthorization=\(AVCaptureDevice.authorizationStatus(for: .audio).rawValue)")
    exit(0)
}

let app = NSApplication.shared
// A second copy must not open another capture stream.
if let identifier = Bundle.main.bundleIdentifier,
   let existing = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
       .first(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
    existing.activate()
    exit(0)
}
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
