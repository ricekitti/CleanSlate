// CleanSlate — lock your keyboard or your whole screen while you wipe it down.
// Build: ./build.sh   (needs Accessibility permission to block input)

import AppKit
import SwiftUI
import ApplicationServices

// MARK: - Input blocking (CGEventTap)

enum LockMode { case none, keyboard, screen }

final class InputBlocker {
    static let shared = InputBlocker()

    private(set) var mode: LockMode = .none
    fileprivate var tap: CFMachPort?
    private var source: CFRunLoopSource?

    var onEscDown: (() -> Void)?
    var onEscUp: (() -> Void)?
    var onSpace: (() -> Void)?
    var onBlocked: (() -> Void)?

    func start(_ newMode: LockMode) -> Bool {
        stop()
        var mask: UInt64 = 0
        func add(_ raw: UInt32) { mask |= (1 << UInt64(raw)) }

        // Keyboard: keys, modifiers, and media/brightness keys (NX_SYSDEFINED = 14)
        [CGEventType.keyDown, .keyUp, .flagsChanged].forEach { add($0.rawValue) }
        add(14)

        if newMode == .screen {
            // Mouse / trackpad clicks, movement, drags, scroll
            [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
             .otherMouseDown, .otherMouseUp, .leftMouseDragged, .rightMouseDragged,
             .otherMouseDragged, .scrollWheel, .tabletPointer, .tabletProximity]
                .forEach { add($0.rawValue) }
            // Trackpad gestures: rotate 18, begin 19, end 20, gesture 29, magnify 30,
            // swipe 31, smart-magnify 32, pressure (force click) 34
            [18, 19, 20, 29, 30, 31, 32, 34].forEach { add(UInt32($0)) }
        }

        guard let t = CGEvent.tapCreate(tap: .cghidEventTap,
                                        place: .headInsertEventTap,
                                        options: .defaultTap,
                                        eventsOfInterest: CGEventMask(mask),
                                        callback: tapCallback,
                                        userInfo: nil) else { return false }
        tap = t
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        mode = newMode
        if newMode == .screen { CGAssociateMouseAndMouseCursorPosition(0) } // freeze cursor
        return true
    }

    func stop() {
        if let t = tap { CGEvent.tapEnable(tap: t, enable: false) }
        if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        tap = nil; source = nil
        if mode == .screen { CGAssociateMouseAndMouseCursorPosition(1) }
        mode = .none
    }
}

private let tapCallback: CGEventTapCallBack = { _, type, event, _ in
    let b = InputBlocker.shared
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let t = b.tap { CGEvent.tapEnable(tap: t, enable: true) }
        return Unmanaged.passUnretained(event)
    }
    if b.mode == .none { return Unmanaged.passUnretained(event) }

    if type == .keyDown || type == .keyUp {
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        if code == 53 { // Esc
            if type == .keyDown && !isRepeat { b.onEscDown?() }
            if type == .keyUp { b.onEscUp?() }
        }
        if code == 49 && type == .keyDown && !isRepeat { b.onSpace?() } // Space
        if type == .keyDown && !isRepeat { b.onBlocked?() }
    }
    return nil // swallow
}

// MARK: - App state

final class AppState: ObservableObject {
    @Published var mode: LockMode = .none
    @Published var trusted = AXIsProcessTrusted()
    @Published var escProgress: Double = 0
    @Published var whiteScreen = false
    @Published var remaining = 0
    @Published var blockedCount = 0
    @Published var showHints = true
    @AppStorage("autoUnlockSeconds") var autoUnlockSeconds = 60

    private var overlays: [NSWindow] = []
    private var holdTimer: Timer?
    private var holdStart = Date()
    private var countdown: Timer?
    private var trustPoll: Timer?
    private let blocker = InputBlocker.shared

    init() {
        trustPoll = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.trusted = AXIsProcessTrusted()
        }
        blocker.onEscDown = { [weak self] in self?.escDown() }
        blocker.onEscUp = { [weak self] in self?.escUp() }
        blocker.onSpace = { [weak self] in
            guard let s = self, s.mode == .screen else { return }
            s.whiteScreen.toggle()
        }
        blocker.onBlocked = { [weak self] in self?.blockedCount += 1 }
    }

    func requestAccess() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func lockKeyboard() { lock(.keyboard) }
    func lockScreen() { lock(.screen) }

    private func lock(_ m: LockMode) {
        guard trusted else { requestAccess(); return }
        blockedCount = 0; whiteScreen = false; escProgress = 0; showHints = true
        NSApp.activate(ignoringOtherApps: true)
        guard blocker.start(m) else { trusted = false; requestAccess(); return }
        mode = m
        showOverlays(for: m)

        if m == .screen {
            NSApp.presentationOptions = [.hideDock, .hideMenuBar]
            NSCursor.hide()
            remaining = autoUnlockSeconds
            countdown = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                guard let s = self else { return }
                s.remaining -= 1
                if s.remaining <= 0 { s.unlock() }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                withAnimation(.easeOut(duration: 0.8)) { self?.showHints = false }
            }
        }
    }

    func unlock() {
        blocker.stop()
        holdTimer?.invalidate(); holdTimer = nil
        countdown?.invalidate(); countdown = nil
        overlays.forEach { $0.orderOut(nil) }
        overlays.removeAll()
        if mode == .screen { NSCursor.unhide() }
        NSApp.presentationOptions = []
        mode = .none
        escProgress = 0
        NSApp.windows.first { $0.identifier?.rawValue == "main" }?.makeKeyAndOrderFront(nil)
    }

    private func escDown() {
        guard mode == .screen, holdTimer == nil else { return }
        holdStart = Date()
        withAnimation { showHints = true }
        holdTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            guard let s = self else { return }
            let p = Date().timeIntervalSince(s.holdStart) / 3.0
            s.escProgress = min(1, p)
            if p >= 1 { s.unlock() }
        }
    }

    private func escUp() {
        holdTimer?.invalidate(); holdTimer = nil
        escProgress = 0
    }

    private func showOverlays(for m: LockMode) {
        for (i, screen) in NSScreen.screens.enumerated() {
            let w = NSWindow(contentRect: screen.frame, styleMask: [.borderless],
                             backing: .buffered, defer: false, screen: screen)
            w.isReleasedWhenClosed = false
            w.level = .screenSaver
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            w.isOpaque = (m == .screen)
            w.backgroundColor = .clear
            w.hasShadow = false
            let root: AnyView = m == .keyboard
                ? AnyView(KeyboardOverlay(state: self, isPrimary: i == 0))
                : AnyView(ScreenOverlay(state: self, isPrimary: i == 0))
            w.contentView = NSHostingView(rootView: root)
            w.setFrame(screen.frame, display: true)
            w.makeKeyAndOrderFront(nil)
            overlays.append(w)
        }
    }
}

// MARK: - Views

struct MainView: View {
    @ObservedObject var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("CleanSlate").font(.title2.bold())
                    Text("Lock input, wipe away, unlock.").foregroundStyle(.secondary)
                }
            }

            if !state.trusted {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "lock.shield").font(.title2).foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Accessibility access needed").font(.headline)
                        Text("macOS only lets apps block the keyboard and trackpad with this permission. Turn on CleanSlate in System Settings → Privacy & Security → Accessibility.")
                            .font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Open Settings") { state.requestAccess() }
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.orange.opacity(0.12)))
            }

            HStack(spacing: 14) {
                ModeCard(icon: "keyboard", title: "Clean Keyboard",
                         detail: "Every key is ignored. Click Unlock with your mouse or trackpad when you're done.",
                         enabled: state.trusted, action: state.lockKeyboard)
                ModeCard(icon: "display", title: "Clean Screen",
                         detail: "Screen goes black and the trackpad, mouse and keys are blocked. Hold Esc for 3 seconds to exit.",
                         enabled: state.trusted, action: state.lockScreen)
            }

            HStack {
                Text("Clean Screen auto-unlocks after")
                Picker("", selection: $state.autoUnlockSeconds) {
                    Text("30 s").tag(30); Text("1 min").tag(60)
                    Text("2 min").tag(120); Text("5 min").tag(300)
                }
                .labelsHidden().frame(width: 90)
                Spacer()
            }
            .font(.callout).foregroundStyle(.secondary)
        }
        .padding(26)
        .frame(width: 580)
    }
}

struct ModeCard: View {
    let icon: String, title: String, detail: String
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: icon).font(.system(size: 30)).foregroundStyle(.tint)
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Text("Start").font(.callout.weight(.semibold))
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .background(Capsule().fill(Color.accentColor))
                    .foregroundStyle(.white)
            }
            .frame(maxWidth: .infinity, minHeight: 190, alignment: .topLeading)
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 14)
                .fill(Color.primary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 14)
                .strokeBorder(Color.primary.opacity(0.08)))
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
    }
}

struct KeyboardOverlay: View {
    @ObservedObject var state: AppState
    let isPrimary: Bool

    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            Color.black.opacity(0.35)
            if isPrimary {
                VStack(spacing: 18) {
                    Image(systemName: "keyboard.badge.ellipsis")
                        .font(.system(size: 72, weight: .light))
                    Text("Keyboard locked").font(.system(size: 34, weight: .bold))
                    Text("Wipe away — no key will do anything.")
                        .font(.title3).foregroundStyle(.white.opacity(0.75))
                    Text("\(state.blockedCount) keystrokes blocked")
                        .font(.callout.monospacedDigit()).foregroundStyle(.white.opacity(0.55))
                        .contentTransition(.numericText())
                    Button(action: state.unlock) {
                        Label("Unlock", systemImage: "lock.open.fill")
                            .font(.title3.weight(.semibold))
                            .padding(.horizontal, 28).padding(.vertical, 12)
                            .background(Capsule().fill(.white))
                            .foregroundStyle(.black)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 8)
                }
                .foregroundStyle(.white)
            }
        }
        .ignoresSafeArea()
    }
}

struct ScreenOverlay: View {
    @ObservedObject var state: AppState
    let isPrimary: Bool

    var body: some View {
        ZStack {
            (state.whiteScreen ? Color.white : Color.black)
            if isPrimary && (state.showHints || state.escProgress > 0) {
                VStack(spacing: 14) {
                    Spacer()
                    ZStack {
                        Circle().stroke(hintColor.opacity(0.2), lineWidth: 4)
                        Circle().trim(from: 0, to: state.escProgress)
                            .stroke(hintColor, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Text("esc").font(.caption.bold()).foregroundStyle(hintColor)
                    }
                    .frame(width: 44, height: 44)
                    Text("Hold Esc for 3 s to unlock · Space toggles black/white · auto-unlocks in \(state.remaining)s")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(hintColor.opacity(0.7))
                }
                .padding(.bottom, 60)
                .transition(.opacity)
            }
        }
        .ignoresSafeArea()
    }

    private var hintColor: Color { state.whiteScreen ? .black : .white }
}

// MARK: - App delegate

final class AppDelegate: NSObject, NSApplicationDelegate {
    let state = AppState()
    var window: NSWindow!

    func applicationDidFinishLaunching(_ note: Notification) {
        buildMenu()
        window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable],
                          backing: .buffered, defer: false)
        window.identifier = NSUserInterfaceItemIdentifier("main")
        window.title = "CleanSlate"
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: MainView(state: state))
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ note: Notification) { state.unlock() }

    private func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit CleanSlate", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        NSApp.mainMenu = main
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
