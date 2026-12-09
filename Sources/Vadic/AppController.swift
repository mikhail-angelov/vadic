import AppKit
import VadicCore

@MainActor
final class AppController: NSObject, NSApplicationDelegate {
    private enum AnnotationOutput {
        case copy(clipboardChangeCount: Int)
        case paste(target: pid_t)
    }

    private let paths = Paths.standard
    private let recorder = Recorder()
    private let muter = OutputMuter()
    private let bundleWatcher = BundleWatcher()
    private let ui = StatusUI()
    private var overlay: Overlay?
    private var machine = DictationStateMachine()
    private var config: Config!
    private lazy var engine = WhisperEngine(config: config.engine, language: config.language,
                                            prompt: config.prompt, serverLog: paths.serverLog)
    private var hotkey: Hotkey?
    private var sigterm: DispatchSourceSignal?
    private var recordingLimit: Timer?
    private var reloadPending = false
    private var annotationMode = false
    private var recordingIsAnnotation = false
    private var annotationDraft: AnnotationDraft?
    private var pendingAnnotationOutput: AnnotationOutput?
    private var annotationPaste: Task<Void, Never>?
    private var annotationModeNoticePending = false
    private var serverStartup: Task<Void, Never>?
    private var processing: Task<Void, Never>?
    private var isTerminating = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        // `kill`/logout send SIGTERM, which skips applicationShouldTerminate and would orphan whisper-server.
        signal(SIGTERM, SIG_IGN)
        sigterm = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        // Leave the GCD block first: terminate waits on main-actor work that needs the main queue.
        sigterm?.setEventHandler { RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } } }
        sigterm?.resume()

        ui.onOpenConfig = { [unowned self] in NSWorkspace.shared.open(paths.config) }
        ui.onReloadConfig = { [unowned self] in requestReload() }
        ui.onOpenHistory = { [unowned self] in
            try? FileManager.default.createDirectory(at: paths.history, withIntermediateDirectories: true)
            NSWorkspace.shared.open(paths.history)
        }
        ui.onToggleAnnotationMode = { [unowned self] in toggleAnnotationMode() }
        ui.onCopyAnnotations = { [unowned self] in copyAnnotations() }
        ui.onPasteAnnotations = { [unowned self] in requestAnnotationPaste() }
        ui.onNewAnnotationDraft = { [unowned self] in newAnnotationDraft() }
        ui.onPermissions = { Permissions.explainMissing() }
        ui.onToggleLocalWhisper = { [unowned self] in
            guard var updated = self.config else { return }
            updated.engine.useLocalWhisper(!updated.engine.startServer)
            do {
                try ConfigStore.save(updated, to: paths.config)
                requestReload()
            } catch {
                display(.error("could not save Whisper mode: \(error.localizedDescription)"))
            }
        }
        ui.onToggleLaunchAtLogin = { [unowned self] in
            do { try LaunchAtLogin.toggle() } catch { display(.error("launch at login: \(error.localizedDescription)")) }
        }

        reload()
        do {
            let draft = try AnnotationDraft(url: paths.root.appending(path: "annotations.json"))
            annotationDraft = draft
            ui.annotationCount = draft.fragments.count
        } catch {
            display(.error("could not load annotations: \(error.localizedDescription)"))
        }
        bundleWatcher.start()
        do { try LaunchAtLogin.enableOnFirstLaunch() } catch { ui.show(.error("launch at login: \(error.localizedDescription)")) }
        let store = HistoryStore(root: paths.history)
        let config = config!
        Task {
            let lastText = await Task.detached {
                store.prune(audioDays: config.audioRetentionDays, historyDays: config.historyRetentionDays)
                return store.latestText()
            }.value
            if let lastText, !ui.hasLast { ui.setLast(lastText) }
        }
        Task {
            await Permissions.request()
            Permissions.explainMissing()
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        isTerminating = true
        reloadPending = false
        serverStartup?.cancel()
        processing?.cancel()
        annotationPaste?.cancel()
        hotkey?.stop()
        stopRecordingLimit()
        recorder.cancel()
        _ = machine.cancelRecording()
        muter.restore()
        let engine = engine
        let serverStartup = serverStartup
        let processing = processing
        let annotationPaste = annotationPaste
        Task {
            await engine.shutdown()
            await serverStartup?.value
            await processing?.value
            await annotationPaste?.value
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    private func reload() {
        guard !isTerminating else { return }
        let defaults = Config.defaults(paths: paths)
        var loadError: String?
        do {
            config = try ConfigStore.load(from: paths.config, defaults: defaults)
        } catch {
            config = defaults
            loadError = "config could not be read, using defaults: \(error.localizedDescription)"
        }

        let config = config!
        serverStartup?.cancel()
        let models = paths.models
        serverStartup = Task { [weak self, engine] in
            await engine.reconfigure(config: config.engine, language: config.language, prompt: config.prompt)
            do {
                // First launch: fetch the model and VAD instead of shipping 575 MB inside the bundle.
                for model in ModelDownloader.missing(for: config.engine, in: models) {
                    self?.showDownload(0)
                    try await ModelDownloader.download(model, to: models) { fraction in
                        Task { @MainActor in self?.showDownload(fraction) }
                    }
                }
                if self?.machine.state == .idle { self?.display(.idle) }
                try await engine.ensureServer()
            } catch {
                guard !Task.isCancelled, let self, !self.isTerminating else { return }
                self.ui.show(.error(error.localizedDescription))
            }
        }

        if !config.overlay { overlay?.show(.idle) }
        overlay = config.overlay ? (overlay ?? Overlay()) : nil
        ui.overlayShowsRecording = config.overlay
        ui.usesLocalWhisper = config.engine.startServer
        recorder.onLevel = { [weak self] in self?.overlay?.push(level: $0) }

        hotkey?.stop()
        let hotkey = Hotkey(key: config.hotkey)
        hotkey.onPress = { [unowned self] in startRecording() }
        hotkey.onRelease = { [unowned self] in finishRecording() }
        hotkey.onInterrupt = { [unowned self] in cancelRecording() }
        hotkey.onAnnotationShortcut = { [unowned self] shortcut in
            switch shortcut {
            case .toggleMode: toggleAnnotationMode()
            case .copyDraft: copyAnnotations()
            case .pasteDraft: requestAnnotationPaste()
            }
        }
        hotkey.start()
        self.hotkey = hotkey
        ui.setRegisteredShortcuts(hotkey.registeredShortcuts)

        if let loadError { ui.show(.error(loadError)) }
    }

    /// Swapping the hotkey or engine mid-dictation would lose the key release or kill the running request,
    /// so a reload waits until the app is idle.
    private func requestReload() {
        guard !isTerminating else { return }
        if machine.state == .idle, annotationPaste == nil {
            reload()
        } else {
            reloadPending = true
        }
    }

    /// Every way back to idle goes through here, so a deferred reload is never forgotten.
    private func returnToIdle(showing state: StatusUI.Display = .idle) {
        display(state)
        let showNotice = if case .idle = state { true } else { false }
        if let pendingAnnotationOutput {
            self.pendingAnnotationOutput = nil
            outputAnnotations(pendingAnnotationOutput, showNotice: showNotice)
        } else if annotationModeNoticePending, showNotice {
            showAnnotationModeNotice()
        }
        annotationModeNoticePending = false
        guard reloadPending, annotationPaste == nil else { return }
        reloadPending = false
        reload()
    }

    private func stopRecordingLimit() {
        recordingLimit?.invalidate()
        recordingLimit = nil
    }

    /// Download progress never covers a dictation that started meanwhile.
    private func showDownload(_ fraction: Double) {
        if machine.state == .idle { display(.downloading(fraction)) }
    }

    private func display(_ state: StatusUI.Display) {
        ui.show(state)
        overlay?.show(state)
    }

    private func toggleAnnotationMode() {
        guard !isTerminating else { return }
        guard annotationDraft != nil else {
            display(.error("the annotation draft could not be loaded"))
            return
        }
        annotationMode.toggle()
        ui.setAnnotationMode(annotationMode)
        if machine.state == .idle {
            showAnnotationModeNotice()
        } else {
            annotationModeNoticePending = true
        }
    }

    private func showAnnotationModeNotice() {
        overlay?.showNotice(annotationMode ? "Annotations" : "Dictation",
                            symbol: annotationMode ? "doc.text" : "mic")
    }

    private func copyAnnotations() {
        outputAnnotations(.copy(clipboardChangeCount: NSPasteboard.general.changeCount))
    }

    private func requestAnnotationPaste() {
        guard !isTerminating else { return }
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            overlay?.showNotice("Focus a text field to paste annotations", symbol: "doc.on.clipboard")
            return
        }
        outputAnnotations(.paste(target: app.processIdentifier))
    }

    private func outputAnnotations(_ output: AnnotationOutput, showNotice: Bool = true) {
        guard !isTerminating, annotationPaste == nil else { return }
        guard machine.state == .idle else {
            pendingAnnotationOutput = output
            return
        }
        guard let draft = annotationDraft, !draft.fragments.isEmpty else {
            if showNotice { overlay?.showNotice("Annotation draft is empty", symbol: "doc.text") }
            return
        }
        switch output {
        case .copy(let clipboardChangeCount):
            guard clipboardChangeCount == NSPasteboard.general.changeCount else {
                if showNotice { overlay?.showNotice("Clipboard changed. Copy annotations again.", symbol: "doc.on.clipboard") }
                return
            }
            let copied = Inserter.copyToClipboard(draft.text)
            guard showNotice else { return }
            if copied {
                overlay?.showNotice("Annotations copied", symbol: "checkmark")
            } else {
                display(.error("could not copy annotations"))
            }
        case .paste(let target):
            pasteAnnotations(draft.text, into: target)
        }
    }

    private func pasteAnnotations(_ text: String, into target: pid_t) {
        annotationPaste = Task {
            var outcome = StatusUI.Display.idle
            do {
                try Task.checkCancellation()
                guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier == target else {
                    throw EngineError("focus changed before pasting annotations")
                }
                _ = try await Inserter.insert(text, mode: .paste, pressReturn: false)
                try Task.checkCancellation()
                let entry = HistoryEntry(date: Date(), durationSec: 0, text: text, engine: nil, model: nil,
                                         insertMode: .paste, inserted: true, frontApp: app.bundleIdentifier, error: nil)
                do {
                    try HistoryStore(root: paths.history).save(entry, audio: nil, keepAudio: false)
                    try annotationDraft?.clear()
                    ui.annotationCount = 0
                    ui.setLast(text)
                } catch {
                    throw EngineError("annotations pasted, draft kept: \(error.localizedDescription)")
                }
            } catch {
                outcome = .error(error.localizedDescription)
            }
            annotationPaste = nil
            guard !isTerminating else { return }
            returnToIdle(showing: outcome)
            if case .idle = outcome {
                overlay?.showNotice("Annotations pasted · Draft cleared", symbol: "checkmark")
            }
        }
    }

    private func newAnnotationDraft() {
        guard !isTerminating, machine.state == .idle, annotationPaste == nil,
              annotationDraft?.fragments.isEmpty == false else { return }
        let alert = NSAlert()
        alert.messageText = "Start a new annotation draft?"
        alert.informativeText = "This clears all fragments from the current draft."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Start New Draft")
        NSApp.activate()
        guard alert.runModal() == .alertSecondButtonReturn, !isTerminating,
              machine.state == .idle, annotationPaste == nil else { return }
        do {
            try annotationDraft?.clear()
            ui.annotationCount = 0
        } catch {
            display(.error("could not clear annotations: \(error.localizedDescription)"))
        }
    }

    private func startRecording() {
        guard !isTerminating, annotationPaste == nil else { return }
        let now = Date()
        guard machine.startRecording(at: now) else { return }
        recordingIsAnnotation = annotationMode
        if config.muteWhileRecording { muter.mute() }
        do {
            try recorder.start(to: paths.recordings.appending(path: "\(UUID().uuidString).wav"))
            recordingLimit = Timer.scheduledTimer(withTimeInterval: config.maxRecordingMinutes * 60, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.finishRecording() }
            }
            display(.recording(since: now))
        } catch {
            _ = machine.cancelRecording()
            muter.restore()
            returnToIdle(showing: .error(error.localizedDescription))
        }
    }

    private func cancelRecording() {
        guard machine.cancelRecording() else { return }
        stopRecordingLimit()
        recorder.cancel()
        muter.restore()
        returnToIdle()
    }

    private func finishRecording() {
        guard machine.stopRecording() else { return }
        stopRecordingLimit()
        let stopped = recorder.stop()
        muter.restore()
        guard let recording = stopped else {
            machine.finishProcessing()
            returnToIdle()
            return
        }
        let verdict = AudioGate.evaluate(durationSec: recording.durationSec, peakDb: recording.peakDb,
                                         minDurationSec: config.minDurationSec, thresholdDb: config.silenceThresholdDb)
        guard verdict == .accept else {
            // Accidental tap or silence: no text, no history, no leftover file.
            try? FileManager.default.removeItem(at: recording.url)
            machine.finishProcessing()
            returnToIdle()
            return
        }

        display(.processing)
        let config = config!
        let engine = engine
        let serverStartup = serverStartup
        let savesAnnotation = recordingIsAnnotation
        processing = Task {
            await serverStartup?.value
            let outcome = await process(recording, config: config, engine: engine, savesAnnotation: savesAnnotation)
            machine.finishProcessing()
            guard !isTerminating else { return }
            returnToIdle(showing: outcome)
        }
    }

    private func process(_ recording: Recording, config: Config, engine: WhisperEngine,
                         savesAnnotation: Bool) async -> StatusUI.Display {
        var entry = HistoryEntry(date: Date(), durationSec: recording.durationSec, text: nil, engine: nil,
                                 model: config.engine.modelPath, insertMode: config.insertMode, inserted: false,
                                 frontApp: nil, error: nil)
        var display = StatusUI.Display.idle
        do {
            // A failed normalization still leaves a usable recording, so it never fails the dictation.
            try? await Task.detached { try AudioNormalizer.normalize(recording.url) }.value
            let result = try await engine.transcribe(recording.url)
            try Task.checkCancellation()
            entry.engine = result.engine
            if result.engine == "gigaam", let gigaAM = config.engine.gigaAMFallback {
                entry.model = gigaAM.modelDirectory
            }
            let text = Replacer.apply(config.replacements, to: result.text)
            guard !text.isEmpty else { throw EngineError("nothing recognized") }
            entry.text = text
            ui.setLast(text)
            if savesAnnotation {
                do {
                    try annotationDraft?.append(text)
                    ui.annotationCount = annotationDraft?.fragments.count ?? 0
                } catch {
                    throw EngineError("could not save annotation: \(error.localizedDescription)")
                }
            } else {
                // Insert wherever focus is now, even if the user switched apps while speaking.
                entry.frontApp = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
                do {
                    // A sent message (Return) needs no separator before the next dictation.
                    let typed = config.appendSpace && !config.pressReturn ? text + " " : text
                    entry.inserted = try await Inserter.insert(typed, mode: config.insertMode, pressReturn: config.pressReturn)
                } catch {
                    if isTerminating { throw error }
                    // Never lose dictated text: leave it on the clipboard for a manual paste.
                    _ = try? await Inserter.insert(text, mode: .clipboard, pressReturn: false)
                    throw EngineError("\(error.localizedDescription). The text is on the clipboard")
                }
            }
            if let reason = result.fallbackReason {
                let fallback = result.engine == "gigaam" ? "GigaAM" : "whisper-cli"
                display = .savedAfterFallback(engine: fallback, reason: reason)
            }
        } catch {
            entry.error = error.localizedDescription
            display = .error(error.localizedDescription)
        }
        do {
            let store = HistoryStore(root: paths.history)
            try await Task.detached {
                try store.save(entry, audio: recording.url, keepAudio: config.keepAudio)
                store.prune(audioDays: config.audioRetentionDays, historyDays: config.historyRetentionDays)
            }.value
        } catch {
            display = .error("history not saved: \(error.localizedDescription)")
        }
        return display
    }
}
