import AppKit

/// Cut, copy, paste, select all and undo for whatever is being edited right now.
///
/// The Edit menu used to act on layers only, so with the cursor in a text field ⌘A selected
/// every layer, ⌘X cut one, and ⌘V could not paste a token into Settings.
@MainActor
enum EditCommands {
    /// The text being edited in `window`, if any. A text field edits through the window's
    /// field editor, which is an `NSText` too.
    static func activeText(in window: NSWindow? = NSApp.keyWindow) -> NSText? {
        window?.firstResponder as? NSText
    }

    /// Send `action` to the text being edited, or do `otherwise` to the layers.
    static func perform(_ action: Selector, in window: NSWindow? = NSApp.keyWindow,
                        otherwise: () -> Void) {
        if let text = activeText(in: window) {
            NSApp.sendAction(action, to: text, from: nil)
        } else {
            otherwise()
        }
    }

    /// Fields in the editor write into the document as you type, so there the document's own
    /// undo covers them. Text in any other window or sheet has only its own.
    static func undoRedo(_ action: String, store: Store?, document: (Store) -> Void) {
        let window = NSApp.keyWindow
        if let store, window?.identifier == WindowConfigurator.editorWindowID {
            document(store)
        } else if let text = activeText(in: window) {
            NSApp.sendAction(Selector((action)), to: text.undoManager, from: nil)
        } else if let store {
            document(store)
        }
    }
}
