import ApplicationServices
import Foundation

/// A focused element read through the macOS Accessibility API.
@MainActor
final class AccessibilityField: TextField {
    private let element: AXUIElement
    private let application: AXUIElement

    init(element: AXUIElement, application: AXUIElement) {
        self.element = element
        self.application = application
        AXUIElementSetMessagingTimeout(element, 1.0)
    }

    var role: String { string(kAXRoleAttribute) ?? "" }

    var isSecure: Bool {
        string(kAXSubroleAttribute) == (kAXSecureTextFieldSubrole as String) || role == "AXSecureTextField"
    }

    var value: String? { isSecure ? nil : string(kAXValueAttribute) }

    var selectedText: String? { isSecure ? nil : string(kAXSelectedTextAttribute) }

    var selectedRange: NSRange? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &raw) == .success,
              let raw, CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(raw as! AXValue, .cfRange, &range), range.location >= 0, range.length >= 0 else { return nil }
        return NSRange(location: range.location, length: range.length)
    }

    func select(_ range: NSRange) -> Bool {
        var cfRange = CFRange(location: range.location, length: range.length)
        guard let value = AXValueCreate(.cfRange, &cfRange) else { return false }
        return AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, value) == .success
    }

    func replaceSelection(with text: String) -> Bool {
        AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFString) == .success
    }

    func ensureFocus() -> Bool {
        if isFocused { return true }
        AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        return isFocused
    }

    private var isFocused: Bool {
        guard let focused = Self.element(application, kAXFocusedUIElementAttribute) else { return false }
        return CFEqual(focused, element)
    }

    private func string(_ attribute: String) -> String? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &raw) == .success else { return nil }
        return raw as? String
    }

    static func element(_ parent: AXUIElement, _ attribute: String) -> AXUIElement? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(parent, attribute as CFString, &raw) == .success,
              let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return (raw as! AXUIElement)
    }
}
