import AppKit
import Carbon
import QuickshotCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private var status: NSStatusItem!
    private let capture = CaptureService()
    private var editors: [Editor] = []
    private var welcome: NSWindow?
    private var diagnostics: NSWindow?
    private let historySession = HistorySession()
    private var historyWindow: HistoryWindow?
    private var hotKey: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private var pendingQuit = false
    private var capturePending = false
    private var quittingCapture = false
    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName: "viewfinder", accessibilityDescription: "Quickshot")
        status.button?.toolTip = "Quickshot — capture and annotate"
        let menu = NSMenu()
        menu.addItem(item("Capture region", #selector(region), "")); menu.addItem(item("Capture window", #selector(windowCapture), "")); menu.addItem(item("Capture main display", #selector(screenCapture), ""))
        menu.addItem(.separator()); menu.addItem(item("Open image…", #selector(openImage), "")); menu.addItem(item("Screenshot history…", #selector(showHistory), "")); menu.addItem(item("Diagnostics…", #selector(showDiagnostics), "")); menu.addItem(.separator()); menu.addItem(item("Quit Quickshot", #selector(quit), "q")); status.menu = menu
        Diagnostics.shared.onChange = { [weak self] in self?.status.button?.image = NSImage(systemSymbolName: Diagnostics.shared.needsAttention ? "exclamationmark.viewfinder" : "viewfinder", accessibilityDescription: Diagnostics.shared.needsAttention ? "Quickshot needs attention" : "Quickshot") }
        registerShortcut()
        historySession.onChange = { [weak self] in if self?.historyWindow?.window?.isVisible == true { self?.historyWindow?.reload() } }
        if CommandLine.arguments.contains("--demo") { show(Fixture.document()) }
        else { showWelcome() }
    }
    private func item(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem { let i = NSMenuItem(title: title, action: action, keyEquivalent: key); i.target = self; return i }
    private func buildMenu() {
        let menu = NSMenu()
        let app = NSMenuItem(); let appMenu = NSMenu(); appMenu.addItem(item("About Quickshot", #selector(about), "")); appMenu.addItem(.separator()); appMenu.addItem(item("Quit Quickshot", #selector(quit), "q")); app.submenu = appMenu; menu.addItem(app)
        let file = NSMenuItem(title: "File", action: nil, keyEquivalent: ""); let fm = NSMenu()
        let region = item("Capture region", #selector(region), "4"); region.keyEquivalentModifierMask = [.command, .control, .option]; fm.addItem(region)
        fm.addItem(item("Capture window", #selector(windowCapture), "")); fm.addItem(item("Capture main display", #selector(screenCapture), "")); fm.addItem(item("Open image…", #selector(openImage), "o")); fm.addItem(item("Screenshot history…", #selector(showHistory), "h")); let copy = item("Copy image", #selector(copyImage), "c"); copy.keyEquivalentModifierMask = [.command, .shift]; fm.addItem(copy); fm.addItem(item("Save image…", #selector(saveImage), "s")); fm.addItem(item("Export PDF…", #selector(exportPDF), "")); file.submenu = fm; menu.addItem(file)
        let edit = NSMenuItem(title: "Edit", action: nil, keyEquivalent: ""); let em = NSMenu()
        em.addItem(item("Undo annotation", #selector(undo), "z")); let redo = item("Redo annotation", #selector(redo), "z"); redo.keyEquivalentModifierMask = [.command, .shift]; em.addItem(redo)
        em.addItem(.separator())
        for (title, action, key) in [("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"), ("Paste", #selector(NSText.paste(_:)), "v"), ("Select all", #selector(NSText.selectAll(_:)), "a")] { em.addItem(NSMenuItem(title: title, action: action, keyEquivalent: key)) }
        edit.submenu = em; menu.addItem(edit); NSApp.mainMenu = menu
    }
    private var activeEditor: Editor? { editors.first { $0.window === NSApp.keyWindow } }
    @objc private func copyImage() { activeEditor?.copyImage() }
    @objc private func saveImage() { activeEditor?.saveImage() }
    @objc private func exportPDF() { activeEditor?.exportPDF() }
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(exportPDF) { return activeEditor != nil }
        return true
    }
    @objc private func undo() { if NSApp.keyWindow?.firstResponder is NSTextView { NSApp.keyWindow?.undoManager?.undo() } else { activeEditor?.undoEdit() } }
    @objc private func redo() { if NSApp.keyWindow?.firstResponder is NSTextView { NSApp.keyWindow?.undoManager?.redo() } else { activeEditor?.redoEdit() } }
    @objc func region() { start(.region) }
    @objc private func windowCapture() { start(.window) }
    @objc private func screenCapture() { start(.screen) }
    private func start(_ mode: CaptureMode) {
        guard !capturePending, !capture.isCapturing, NSApp.modalWindow == nil, !NSApp.windows.contains(where: { $0.attachedSheet != nil }) else { return }
        let attempt = Diagnostics.shared.begin("capture_\(mode.rawValue)")
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            Diagnostics.shared.finish("capture_\(mode.rawValue)", attempt, outcome: .rejected, code: .capturePermission)
            let alert = NSAlert(); alert.messageText = "Screen Recording access needed"; alert.informativeText = ErrorCode.capturePermission.message
            alert.addButton(withTitle: "Open settings"); alert.addButton(withTitle: "Later")
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!) }
            return
        }
        capturePending = true
        let visible = NSApp.windows.filter { $0.isVisible }
        visible.forEach { $0.orderOut(nil) }
        // Capture waits for the window server to remove our editor chrome.
        DispatchQueue.main.asyncAfter(deadline: .now()+0.2) { [weak self] in
            guard let self else { return }
            if self.quittingCapture {
                self.capturePending = false
                Diagnostics.shared.finish("capture_\(mode.rawValue)", attempt, outcome: .cancelled)
                NSApp.reply(toApplicationShouldTerminate: true)
                return
            }
            self.capture.start(mode) { result in
                self.capturePending = false
                if self.quittingCapture {
                    Diagnostics.shared.finish("capture_\(mode.rawValue)", attempt, outcome: .cancelled)
                    NSApp.reply(toApplicationShouldTerminate: true)
                    return
                }
                visible.forEach { $0.orderFront(nil) }
                switch result {
                case .captured(let doc):
                    Diagnostics.shared.finish("capture_\(mode.rawValue)", attempt, outcome: .success); self.show(doc)
                case .cancelled: Diagnostics.shared.finish("capture_\(mode.rawValue)", attempt, outcome: .cancelled)
                case .failed(let error):
                    Diagnostics.shared.finish("capture_\(mode.rawValue)", attempt, outcome: .failure, code: error.code); self.showError(error.code)
                }
            }
        }
    }
    private func show(_ document: Document) {
        welcome?.orderOut(nil)
        let editor = Editor(model: document)
        historySession.track(editor)
        present(editor)
    }
    private func present(_ editor: Editor) {
        if editors.contains(where: { $0 === editor }) { editor.showWindow(nil); NSApp.activate(ignoringOtherApps: true); return }
        editor.onClose = { [weak self, weak editor] in self?.editors.removeAll { $0 === editor } }
        editor.newCapture = { [weak self] in self?.region() }
        editor.openHistory = { [weak self] in self?.showHistory() }
        editors.append(editor); editor.showWindow(nil); NSApp.activate(ignoringOtherApps: true)
    }
    @objc private func showHistory() {
        guard !capturePending, !capture.isCapturing, NSApp.modalWindow == nil else { return }
        if historyWindow == nil {
            let browser = HistoryWindow(session: historySession)
            browser.openEditor = { [weak self] in self?.present($0) }
            browser.newCapture = { [weak self] in self?.region() }; browser.openImage = { [weak self] in self?.openImage() }
            historyWindow = browser
        }
        historyWindow?.reload(); historyWindow?.showWindow(nil); NSApp.activate(ignoringOtherApps: true)
    }
    @objc private func openImage() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.png, .jpeg, .tiff]; panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { show(try Document(data: Data(contentsOf: url))) } catch { showError(.imageUnreadable) }
    }
    private func showError(_ code: ErrorCode) { let alert = NSAlert(); alert.messageText = "Quickshot"; alert.informativeText = code.message; alert.addButton(withTitle: "OK"); alert.runModal() }
    private func showWelcome() {
        let w = WelcomeWindow(target: self, capture: #selector(region), openImage: #selector(openImage), history: #selector(showHistory))
        welcome = w; w.center(); w.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    }
    @objc private func showDiagnostics() {
        diagnostics?.close()
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 450, height: 330), styleMask: [.titled, .closable], backing: .buffered, defer: false); w.title = "Quickshot diagnostics"; w.isReleasedWhenClosed = false
        let text = NSTextField(wrappingLabelWithString: Diagnostics.shared.summary); text.frame = NSRect(x: 24, y: 20, width: 402, height: 285); text.autoresizingMask = [.width, .height]; w.contentView!.addSubview(text); diagnostics = w; w.center(); w.makeKeyAndOrderFront(nil)
    }
    @objc private func about() { NSApp.orderFrontStandardAboutPanel(options: [.applicationName: "Quickshot", .applicationVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.3.0", .credits: NSAttributedString(string: "A local screenshot and annotation app.")]) }
    @objc private func quit() { NSApp.terminate(nil) }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard editors.contains(where: { $0.window?.isDocumentEdited == true }) else { return finishQuit() }
        guard !pendingQuit else { return .terminateCancel }
        pendingQuit = true
        let alert = NSAlert(); alert.messageText = "Quit without saving your work?"; alert.informativeText = "Some images or annotations haven’t been saved. Keep Quickshot open to retry history saving or copy or save a PNG."; alert.addButton(withTitle: "Keep editing"); alert.addButton(withTitle: "Quit and discard")
        let discard = alert.runModal() == .alertSecondButtonReturn; pendingQuit = false
        return discard ? finishQuit() : .terminateCancel
    }
    private func finishQuit() -> NSApplication.TerminateReply {
        if capturePending || capture.isCapturing {
            quittingCapture = true; capture.cancel(); return .terminateLater
        }
        return .terminateNow
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { if !flag { showWelcome() }; return true }
    private func registerShortcut() {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let ref = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, _, ref in
            guard let ref else { return OSStatus(eventNotHandledErr) }
            let delegate = Unmanaged<AppDelegate>.fromOpaque(ref).takeUnretainedValue()
            DispatchQueue.main.async { delegate.region() }; return noErr
        }, 1, &type, ref, &eventHandler)
        let id = EventHotKeyID(signature: 0x51534854, id: 1)
        let result = RegisterEventHotKey(UInt32(kVK_ANSI_4), UInt32(controlKey | optionKey | cmdKey), id, GetApplicationEventTarget(), 0, &hotKey)
        if result != noErr {
            let attempt = Diagnostics.shared.begin("shortcut")
            Diagnostics.shared.finish("shortcut", attempt, outcome: .failure, code: .shortcutUnavailable)
            showError(.shortcutUnavailable)
        }
    }
}
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
