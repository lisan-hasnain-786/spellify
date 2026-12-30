import AppKit
import OSLog
import ServiceManagement
import SpellifyCore

/// The menu bar app.
@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static let aiKey = "useOnDeviceAI"
    private static let scopeKey = "checkScope"
    /// Records what happened after the shortcut, never any text. Read it in Console.
    private static let log = Logger(subsystem: "app.spellify.mac", category: "shortcut")

    private var statusItem: NSStatusItem!
    private var hotKey: HotKey?
    private let desktop = MacDesktop()
    private lazy var session = TextSession(desktop: desktop)
    private let dictionary = PersonalDictionary()
    private var engine: CheckEngine?
    private var suggestions: SuggestionWindowController?
    private lazy var wordList = WordListWindowController(dictionary: dictionary)
    private var busy = false
    private var keyMonitor: Any?
    private var aiItem: NSMenuItem!
    private var scopeMenu: NSMenu!
    /// What the open window is checking.
    private var current: Capture?
    private var loginItem: NSMenuItem!
    private var permissionItem: NSMenuItem!

    public override init() { super.init() }

    /// `Spellify --self-test`: checks that the bundled app can load its rules, correct text
    /// and register Control+Command+Shift+S, then exits. Reads nothing from other apps.
    public static func selfTest() -> Int32 {
        do {
            let rules = try RuleEngine(contentsOf: rulesURL())
            let words = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let engine = CheckEngine(rules: rules, dictionary: PersonalDictionary(fileURL: words))
            let text = "I has teh cat."
            let issues = engine.check(text)
            let result = Corrector.apply(issues, choices: Corrector.defaultChoices(for: issues), to: text)
            print("rules loaded: \(rules.count)")
            print("correction: \(text) -> \(result)")
            let hotKey = HotKey.summon {}
            print("Control+Command+Shift+S registered: \(hotKey != nil ? "yes" : "no")")
            let delegate = AppDelegate()
            delegate.buildStatusItem()
            let label = delegate.statusItem.button?.accessibilityLabel() ?? "none"
            let menu = delegate.statusItem.menu
            if let menu { delegate.menuNeedsUpdate(menu) }
            let titles = menu?.items.filter { !$0.isSeparatorItem && !$0.isHidden }.map(\.title) ?? []
            NSStatusBar.system.removeStatusItem(delegate.statusItem)
            print("menu bar item label: \(label)")
            print("menu: \(titles.joined(separator: "; "))")
            print("Accessibility access: \(MacDesktop.hasAccessibilityPermission ? "allowed" : "not yet allowed")")
            print("on-device AI available: \(AIProofreader.isAvailable ? "yes" : "no")")
            return result == "I have the cat." && hotKey != nil && label == "Spellify" ? 0 : 1
        } catch {
            print("self-test failed: \(error)")
            return 1
        }
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: [Self.aiKey: true])
        buildMainMenu()
        buildStatusItem()
        do {
            engine = CheckEngine(rules: try RuleEngine(contentsOf: Self.rulesURL()), dictionary: dictionary)
        } catch {
            show(title: "Spellify could not load its grammar rules", message: "Install Spellify again. \(error.localizedDescription)")
            NSApp.terminate(nil)
            return
        }
        hotKey = HotKey.summon { [weak self] in MainActor.assumeIsolated { self?.summon() } }
        if hotKey == nil {
            show(title: "Control+Command+Shift+S is not available",
                 message: "Another app may be using this shortcut. Quit that app, then open Spellify again.")
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated { self?.suggestions?.handleCommandReturn(event) ?? false }
            return handled ? nil : event
        }
        let registered = hotKey != nil, allowed = MacDesktop.hasAccessibilityPermission
        Self.log.notice("started, shortcut registered: \(registered, privacy: .public), access allowed: \(allowed, privacy: .public)")
        if !allowed { MacDesktop.requestAccessibilityPermission() }
    }

    static func rulesURL() throws -> URL {
        guard let url = Bundle.main.url(forResource: "rules", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return url
    }

    // MARK: - Control+Command+Shift+S

    private func summon() {
        if let open = suggestions {
            open.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        guard !busy, let engine else { Self.log.notice("shortcut ignored: busy or not ready"); return }
        let allowed = MacDesktop.hasAccessibilityPermission
        Self.log.notice("shortcut pressed, access allowed: \(allowed, privacy: .public)")
        guard allowed else { explainPermission(); return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let capture = try await session.capture(checking: Self.defaultScope)
                Self.log.notice("read \(capture.text.utf16.count, privacy: .public) characters from \(capture.app.bundleIdentifier, privacy: .public)")
                dictionary.load()
                showSuggestions(for: capture, issues: engine.check(capture.text, startsSentence: capture.startsSentence))
            } catch let error as CaptureError {
                Self.log.notice("nothing read: \(error.message, privacy: .public)")
                let app = desktop.frontApp
                show(title: "Nothing to check", message: error.message)
                if let app { _ = await desktop.activate(app) }
            } catch {
                show(title: "Spellify could not read the text", message: error.localizedDescription)
            }
        }
    }

    private func showSuggestions(for capture: Capture, issues: [Issue]) {
        current = capture
        let controller = SuggestionWindowController(text: capture.text, issues: issues,
                                                    checking: capture.canChangeScope ? Self.defaultScope : nil)
        controller.onChangeScope = { [weak self, weak controller] scope in
            if let self, let controller { self.change(controller, to: scope) }
        }
        controller.onAddWord = { [weak self] word in
            do {
                try self?.dictionary.add(word)
                return true
            } catch {
                self?.show(title: "The word could not be saved", message: error.localizedDescription)
                return false
            }
        }
        controller.onShowWordList = { [weak self] in self?.wordList.present() }
        controller.onCancel = { [weak self] in
            self?.suggestions = nil
            self?.current = nil
            Task { _ = await self?.desktop.activate(capture.app) }
        }
        controller.onAccept = { [weak self] text in
            self?.suggestions = nil
            let checked = self?.current ?? capture
            self?.current = nil
            self?.apply(text, to: checked)
        }
        suggestions = controller
        controller.present()
        Self.log.notice("window shown with \(issues.count, privacy: .public) suggestions")
        Task { [weak controller] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            let active = NSApp.isActive, focused = controller?.window?.isKeyWindow ?? false
            Self.log.notice("window active: \(active, privacy: .public), has keyboard focus: \(focused, privacy: .public)")
        }
        offerRewrites(for: capture.text, in: controller)
    }

    /// What to check when nothing is selected, as chosen in the menu.
    private static var defaultScope: CheckScope {
        UserDefaults.standard.string(forKey: scopeKey).flatMap(CheckScope.init(rawValue:)) ?? .wholeText
    }

    private func change(_ controller: SuggestionWindowController, to scope: CheckScope) {
        guard let capture = current, let engine else { return }
        do {
            let next = try session.narrow(capture, to: scope)
            current = next
            controller.load(text: next.text, issues: engine.check(next.text, startsSentence: next.startsSentence),
                            checking: scope)
            offerRewrites(for: next.text, in: controller)
        } catch {
            controller.rejectScope((error as? CaptureError)?.message ?? error.localizedDescription)
        }
    }

    private func offerRewrites(for text: String, in controller: SuggestionWindowController) {
        guard UserDefaults.standard.bool(forKey: Self.aiKey), AIProofreader.isAvailable else { return }
        Task { [weak controller] in
            for style in AIProofreader.Style.allCases {
                guard controller?.window?.isVisible == true else { return }
                if let result = await AIProofreader.rewrite(text, style: style) {
                    controller?.addVersion(title: style.title, text: result, for: text)
                }
            }
        }
    }

    private func apply(_ text: String, to capture: Capture) {
        busy = true
        Task {
            defer { busy = false }
            do {
                try await session.replace(capture, with: text)
                Self.log.notice("change applied")
                Layout.announce("Change applied.")
            } catch {
                let message = (error as? ReplaceError)?.message ?? error.localizedDescription
                Self.log.notice("change not applied: \(message, privacy: .public)")
                let alert = NSAlert()
                alert.messageText = "The change was not applied"
                alert.informativeText = message
                alert.addButton(withTitle: "Copy Corrected Text")
                alert.addButton(withTitle: "Close")
                NSApp.activate(ignoringOtherApps: true)
                if alert.runModal() == .alertFirstButtonReturn {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
                _ = await desktop.activate(capture.app)
            }
        }
    }

    // MARK: - Menus

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            if let image = NSImage(systemSymbolName: "text.badge.checkmark", accessibilityDescription: "Spellify") {
                image.isTemplate = true
                button.image = image
            } else {
                button.title = "Spellify"
            }
            button.setAccessibilityLabel("Spellify")
            button.toolTip = "Spellify: press Control+Command+Shift+S in any text field"
        }

        let menu = NSMenu()
        menu.delegate = self
        let hint = NSMenuItem(title: "Press Control+Command+Shift+S in any text field", action: nil, keyEquivalent: "")
        hint.isEnabled = false
        menu.addItem(hint)
        menu.addItem(.separator())
        let scopeItem = NSMenuItem(title: "Check When Nothing Is Selected", action: nil, keyEquivalent: "")
        scopeMenu = NSMenu(title: scopeItem.title)
        for scope in CheckScope.allCases {
            let choice = item(scope.title, #selector(chooseDefaultScope(_:)))
            choice.representedObject = scope.rawValue
            scopeMenu.addItem(choice)
        }
        scopeItem.submenu = scopeMenu
        menu.addItem(scopeItem)
        menu.addItem(item("My Word List…", #selector(showWordList(_:))))
        aiItem = item("On-Device AI Rewrites", #selector(toggleAI(_:)))
        menu.addItem(aiItem)
        loginItem = item("Open at Login", #selector(toggleLogin(_:)))
        menu.addItem(loginItem)
        permissionItem = item("Allow Accessibility Access…", #selector(openPermission(_:)))
        menu.addItem(permissionItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Spellify", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        if AIProofreader.isAvailable {
            aiItem.action = #selector(toggleAI(_:))
            aiItem.title = "On-Device AI Rewrites"
            aiItem.state = UserDefaults.standard.bool(forKey: Self.aiKey) ? .on : .off
        } else {
            aiItem.action = nil
            aiItem.title = "On-Device AI Rewrites (not available on this Mac)"
            aiItem.state = .off
        }
        for choice in scopeMenu.items {
            choice.state = choice.representedObject as? String == Self.defaultScope.rawValue ? .on : .off
        }
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        permissionItem.isHidden = MacDesktop.hasAccessibilityPermission
    }

    /// A menu bar app shows no menu, but needs one for Command+C, V, X, A and Z to work in its windows.
    private func buildMainMenu() {
        let main = NSMenu()
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    @objc private func showWordList(_ sender: Any?) { wordList.present() }

    @objc private func chooseDefaultScope(_ sender: NSMenuItem) {
        UserDefaults.standard.set(sender.representedObject, forKey: Self.scopeKey)
    }

    @objc private func toggleAI(_ sender: Any?) {
        UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: Self.aiKey), forKey: Self.aiKey)
    }

    @objc private func toggleLogin(_ sender: Any?) {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            show(title: "Open at Login could not be changed", message: error.localizedDescription)
        }
    }

    @objc private func openPermission(_ sender: Any?) { MacDesktop.openAccessibilitySettings() }

    private func explainPermission() {
        let alert = NSAlert()
        alert.messageText = "Spellify needs Accessibility access"
        alert.informativeText = "To read and correct text in other apps, switch Spellify on in System Settings, Privacy & Security, Accessibility. On macOS 27 that list is called Device Control and Data Access. Then press Control+Command+Shift+S again."
        alert.addButton(withTitle: "Open Accessibility Settings")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            MacDesktop.requestAccessibilityPermission()
            MacDesktop.openAccessibilitySettings()
        }
    }

    private func show(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
        // Nothing else is open: give the keyboard back to the app the user came from.
        if WordListWindowController.isLastWindow(alert.window) { NSApp.hide(nil) }
    }
}
