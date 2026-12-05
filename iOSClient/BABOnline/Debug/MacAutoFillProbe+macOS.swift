#if os(macOS)
#if DEBUG
import AppKit

/// DEBUG: `-uiAutoFill <username>:<password>` fills the sign-in the way AppKit's AutoFill writes a
/// login (the block in `-[NSAutoFillHeuristicController performTextOperations:resultHandler:]`,
/// macOS 27.2), `-uiAutoFillDelay <s>` (default 2) after the main window appears: the Password
/// field is made first responder, so AutoFill's group (worked out from the window's first
/// responder) holds the Username FIELD and the Password FIELD EDITOR; the username goes in with
/// `setStringValue:` and NSControlTextDidChangeNotification (`_setStringValueAndPostNotification:`)
/// and the password with the field editor's `setString:`, which posts nothing. A UI test can
/// then see whether the text reached the screen's state (Sign In enabled), which a real
/// AutoFill cannot be asked to do in a VM (no credential provider, no saved password there).
/// The fields are found by content type, so the probe works on any Mac sign-in field.
@MainActor
enum MacAutoFillProbe {
    static func start() {
        let defaults = UserDefaults.standard
        guard let spec = defaults.string(forKey: "uiAutoFill"), let colon = spec.firstIndex(of: ":") else { return }
        let username = String(spec[..<colon]), password = String(spec[spec.index(after: colon)...])
        let delay = defaults.object(forKey: "uiAutoFillDelay") != nil ? defaults.double(forKey: "uiAutoFillDelay") : 2
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay)) {
            fill(username: username, password: password)
        }
    }

    static func fill(username: String, password: String) {
        for window in NSApp.windows {
            guard let content = window.contentView,
                  let user = field(in: content, .username),
                  let pass = field(in: content, .password) else { continue }
            window.makeFirstResponder(pass)
            user.stringValue = username
            NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: user)
            if let editor = pass.currentEditor() as? NSTextView {
                editor.string = password
            } else {
                pass.stringValue = password
            }
            return
        }
    }

    private static func field(in view: NSView, _ type: NSTextContentType) -> NSTextField? {
        if let f = view as? NSTextField, f.isEditable, f.contentType == type { return f }
        for sub in view.subviews {
            if let f = field(in: sub, type) { return f }
        }
        return nil
    }
}
#endif
#endif
