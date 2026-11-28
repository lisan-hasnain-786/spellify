import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// The real implementation of `Desktop`, using Accessibility, the clipboard and key events.
@MainActor
public final class MacDesktop: Desktop {
    public init() {}

    public static var hasAccessibilityPermission: Bool { AXIsProcessTrusted() }

    /// Shows macOS's own prompt, which adds Spellify to the Accessibility list for the user to switch on.
    public static func requestAccessibilityPermission() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    public static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    public var secureInputEnabled: Bool { IsSecureEventInputEnabled() }

    public var frontApp: SourceApp? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        return SourceApp(processIdentifier: app.processIdentifier, bundleIdentifier: app.bundleIdentifier ?? "",
                         name: app.localizedName ?? "that app")
    }

    public func focusedField(in app: SourceApp) -> TextField? {
        let application = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(application, 1.0)
        var element = AccessibilityField.element(application, kAXFocusedUIElementAttribute)
        if element == nil {
            // Electron apps build their accessibility tree only when asked.
            AXUIElementSetAttributeValue(application, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            element = AccessibilityField.element(application, kAXFocusedUIElementAttribute)
        }
        return element.map { AccessibilityField(element: $0, application: application) }
    }

    public func activate(_ app: SourceApp) async -> Bool {
        guard let running = NSRunningApplication(processIdentifier: app.processIdentifier),
              !running.isTerminated else { return false }
        NSApp.yieldActivation(to: running)
        running.activate()
        for _ in 0..<40 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier {
                await pause(milliseconds: 120) // let the app restore its own focus
                return true
            }
            await pause(milliseconds: 50)
        }
        return false
    }

    public func copySelection() async -> String? {
        guard await modifiersReleased() else { return nil }
        let pasteboard = NSPasteboard.general
        let saved = PasteboardSnapshot(pasteboard)
        pasteboard.clearContents()
        let cleared = pasteboard.changeCount
        press("c")
        var result: String?
        for _ in 0..<25 {
            await pause(milliseconds: 20)
            if pasteboard.changeCount != cleared {
                await pause(milliseconds: 40)
                // Copied files are not text, even though Finder also offers their names.
                if pasteboard.types?.contains(.fileURL) != true { result = pasteboard.string(forType: .string) }
                break
            }
        }
        saved.restore(to: pasteboard)
        return result
    }

    public func selectAll() async {
        guard await modifiersReleased() else { return }
        press("a")
        await pause(milliseconds: 80)
    }

    public func paste(_ text: String) async {
        guard await modifiersReleased() else { return }
        let pasteboard = NSPasteboard.general
        let saved = PasteboardSnapshot(pasteboard)
        PasteboardSnapshot.writeTemporary(text, to: pasteboard)
        let ours = pasteboard.changeCount
        press("v")
        // The other app reads the clipboard in its own time.
        await pause(milliseconds: 600)
        if pasteboard.changeCount == ours { saved.restore(to: pasteboard) }
    }

    public func pause(milliseconds: Int) async {
        try? await Task.sleep(nanoseconds: UInt64(milliseconds) * 1_000_000)
    }

    /// Synthetic keys must not combine with modifiers the user is still holding from Control+Command+Shift+S.
    private func modifiersReleased() async -> Bool {
        let held: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
        for _ in 0..<150 {
            if CGEventSource.flagsState(.combinedSessionState).intersection(held).isEmpty { return true }
            await pause(milliseconds: 20)
        }
        return false
    }

    private func press(_ character: Character) {
        let code = KeyboardLayout.keyCode(for: character)
        let source = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
            event?.flags = .maskCommand
            event?.post(tap: .cghidEventTap)
        }
    }
}

/// Finds the key that types a letter in the current keyboard layout.
enum KeyboardLayout {
    static func keyCode(for character: Character) -> CGKeyCode {
        let fallback: [Character: Int] = ["a": kVK_ANSI_A, "c": kVK_ANSI_C, "v": kVK_ANSI_V]
        let standard = CGKeyCode(fallback[character] ?? 0)
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return standard }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        return data.withUnsafeBytes { buffer -> CGKeyCode in
            guard let layout = buffer.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return standard }
            // Try the usual key first.
            for code in [Int(standard)] + Array(0..<128) {
                var deadKeys: UInt32 = 0
                var length = 0
                var characters = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDisplay), 0,
                                            UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask),
                                            &deadKeys, characters.count, &length, &characters)
                if status == noErr, length == 1, String(utf16CodeUnits: characters, count: 1) == String(character) {
                    return CGKeyCode(code)
                }
            }
            return standard
        }
    }
}
