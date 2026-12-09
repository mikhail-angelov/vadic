import AppKit

/// Menu-bar icon (idle / recording / processing / error) and the app menu.
@MainActor
final class StatusUI: NSObject {
    enum Display {
        case idle
        case recording(since: Date)
        case processing
        case downloading(Double)
        case savedAfterFallback(engine: String, reason: String)
        case error(String)
    }

    var onOpenConfig: () -> Void = {}
    var onReloadConfig: () -> Void = {}
    var onOpenHistory: () -> Void = {}
    var onPermissions: () -> Void = {}
    var onToggleLaunchAtLogin: () -> Void = {}
    var onToggleLocalWhisper: () -> Void = {}
    var onToggleAnnotationMode: () -> Void = {}
    var onCopyAnnotations: () -> Void = {}
    var onPasteAnnotations: () -> Void = {}
    var onNewAnnotationDraft: () -> Void = {}
    var usesLocalWhisper = false
    var annotationCount = 0 {
        didSet { annotationsItem.title = "Annotations (\(annotationCount))" }
    }

    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let stateLine = NSMenuItem()
    private lazy var lastLine = action("", #selector(copyLast(_:)))
    private let annotationsItem = NSMenuItem(title: "Annotations (0)", action: nil, keyEquivalent: "")
    private lazy var annotationModeItem = action("Annotation Mode", #selector(toggleAnnotationMode))
    private lazy var copyAnnotationsItem = action("Copy Annotations", #selector(copyAnnotations))
    private lazy var pasteAnnotationsItem = action("Paste and Clear Draft", #selector(pasteAnnotations))
    private lazy var newAnnotationDraftItem = action("New Annotation Draft…", #selector(newAnnotationDraft))
    private let permissionsItem = NSMenuItem()
    private lazy var launchAtLoginItem = action("Launch at Login", #selector(toggleLaunchAtLogin))
    private lazy var localWhisperItem = action("Use Local Whisper", #selector(toggleLocalWhisper))
    private var timer: Timer?
    /// When the overlay is on it shows the recording, and macOS adds its own mic indicator,
    /// so the menu-bar icon steps aside while recording. Without the overlay it shows a timer instead.
    var overlayShowsRecording = false
    private var errorReset: Timer?
    private var currentDisplay: Display = .idle
    private var annotationMode = false

    override init() {
        super.init()
        // Keeps the user's position when the item is hidden and shown again.
        item.autosaveName = "vadic"
        let menu = NSMenu()
        menu.delegate = self
        stateLine.isEnabled = false
        lastLine.isHidden = true
        menu.addItem(lastLine)
        menu.addItem(stateLine)
        menu.addItem(.separator())
        let annotations = NSMenu(title: "Annotations")
        annotations.addItem(annotationModeItem)
        annotations.addItem(.separator())
        annotations.addItem(copyAnnotationsItem)
        annotations.addItem(pasteAnnotationsItem)
        annotations.addItem(newAnnotationDraftItem)
        annotationsItem.submenu = annotations
        menu.addItem(annotationsItem)

        let configuration = NSMenu(title: "Configuration")
        configuration.addItem(action("Open Config", #selector(openConfig)))
        configuration.addItem(action("Reload Config", #selector(reloadConfig)))
        configuration.addItem(.separator())
        configuration.addItem(localWhisperItem)
        configuration.addItem(launchAtLoginItem)
        let configurationItem = NSMenuItem(title: "Configuration", action: nil, keyEquivalent: "")
        configurationItem.submenu = configuration
        menu.addItem(configurationItem)

        permissionsItem.target = self
        permissionsItem.action = #selector(permissions)
        menu.addItem(permissionsItem)
        menu.addItem(action("Open History", #selector(openHistory)))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Vadic", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        show(.idle)
    }

    func show(_ display: Display) {
        currentDisplay = display
        timer?.invalidate()
        timer = nil
        errorReset?.invalidate()
        errorReset = nil
        guard let button = item.button else { return }
        if case .recording = display {
            item.isVisible = !overlayShowsRecording
        } else {
            item.isVisible = true
        }
        button.title = ""

        switch display {
        case .idle, .savedAfterFallback:
            currentDisplay = .idle
            setIcon(annotationMode ? "doc.text" : "mic", annotationMode ? "Vadic: annotations" : "Vadic: dictation")
            stateLine.title = "Ready: hold the key and speak"
        case .recording(let since):
            setIcon("mic.fill", "Vadic: recording", color: .systemRed)
            stateLine.title = "Recording…"
            guard !overlayShowsRecording else { break }
            let tick: @MainActor () -> Void = { [weak button] in
                let s = Int(Date().timeIntervalSince(since))
                button?.title = String(format: " %d:%02d", s / 60, s % 60)
            }
            tick()
            timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
                MainActor.assumeIsolated { tick() }
            }
        case .processing:
            setIcon("waveform", "Vadic: transcribing")
            stateLine.title = "Transcribing…"
        case .downloading(let fraction):
            setIcon("arrow.down.circle", "Vadic: downloading model")
            stateLine.title = "Downloading speech model: \(Int(fraction * 100))%"
        case .error(let message):
            setIcon("exclamationmark.triangle.fill", "Vadic: \(message)", color: .systemOrange)
            stateLine.title = "Error: \(message.prefix(120))"
            errorReset = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.show(.idle) }
            }
        }
    }

    func setAnnotationMode(_ enabled: Bool) {
        annotationMode = enabled
        annotationModeItem.state = enabled ? .on : .off
        if case .idle = currentDisplay { show(.idle) }
    }

    func setRegisteredShortcuts(_ registered: Set<AnnotationShortcut>) {
        let shortcuts: [(AnnotationShortcut, NSMenuItem)] = [
            (.toggleMode, annotationModeItem), (.copyDraft, copyAnnotationsItem), (.pasteDraft, pasteAnnotationsItem),
        ]
        for (shortcut, menuItem) in shortcuts {
            let available = registered.contains(shortcut)
            menuItem.keyEquivalent = available ? shortcut.keyEquivalent : ""
            menuItem.keyEquivalentModifierMask = AnnotationShortcut.modifiers
            menuItem.toolTip = available ? nil : "The global shortcut is unavailable."
        }
    }

    var hasLast: Bool { lastLine.representedObject != nil }

    func setLast(_ text: String) {
        lastLine.representedObject = text
        lastLine.title = "Last: \(text.prefix(80))"
        lastLine.toolTip = text
        lastLine.isHidden = false
    }

    /// Template icons are always repainted in the menu-bar colour, so a coloured state uses a palette symbol.
    private func setIcon(_ symbol: String, _ tooltip: String, color: NSColor? = nil) {
        var image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
        if let color {
            image = image?.withSymbolConfiguration(.init(paletteColors: [color]))
            image?.isTemplate = false
        }
        item.button?.image = image
        item.button?.toolTip = tooltip
    }

    private func action(_ title: String, _ selector: Selector) -> NSMenuItem {
        let menuItem = NSMenuItem(title: title, action: selector, keyEquivalent: "")
        menuItem.target = self
        return menuItem
    }

    @objc private func openConfig() { onOpenConfig() }
    @objc private func reloadConfig() { onReloadConfig() }
    @objc private func openHistory() { onOpenHistory() }
    @objc private func permissions() { onPermissions() }
    @objc private func toggleLaunchAtLogin() { onToggleLaunchAtLogin() }
    @objc private func toggleLocalWhisper() { onToggleLocalWhisper() }
    @objc private func toggleAnnotationMode() { onToggleAnnotationMode() }
    @objc private func copyAnnotations() { onCopyAnnotations() }
    @objc private func pasteAnnotations() { onPasteAnnotations() }
    @objc private func newAnnotationDraft() { onNewAnnotationDraft() }
    @objc private func copyLast(_ sender: NSMenuItem) {
        if let text = sender.representedObject as? String {
            Inserter.copyToClipboard(text)
        }
    }
}

extension StatusUI: NSMenuDelegate, NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem === newAnnotationDraftItem {
            switch currentDisplay {
            case .recording, .processing: return false
            default: return annotationCount > 0
            }
        }
        return true
    }

    func menuWillOpen(_ menu: NSMenu) {
        let missing = Permissions.missing
        permissionsItem.isHidden = missing.isEmpty
        permissionsItem.title = "Missing permission: " + missing.map(\.title).joined(separator: ", ") + "…"
        launchAtLoginItem.state = LaunchAtLogin.isEnabled ? .on : .off
        localWhisperItem.state = usesLocalWhisper ? .on : .off
    }
}
