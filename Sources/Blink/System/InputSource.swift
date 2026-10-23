import Carbon

/// Switches the keyboard layout while the panel is up and puts the previous one back on hide.
enum InputSource {
    /// Enabled keyboard layouts and input methods as (id, name).
    static var available: [(id: String, name: String)] {
        let filter = [kTISPropertyInputSourceIsSelectCapable: true] as CFDictionary
        let list = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource] ?? []
        return list.compactMap { src in
            guard let category = string(src, kTISPropertyInputSourceCategory),
                  category == (kTISCategoryKeyboardInputSource as String),
                  let id = string(src, kTISPropertyInputSourceID),
                  let name = string(src, kTISPropertyLocalizedName) else { return nil }
            return (id, name)
        }
    }

    private static var previous: TISInputSource?

    static func switchForPanel() {
        let id = Settings.inputSource
        guard !id.isEmpty, let target = source(id) else { return }
        let current = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        guard string(current, kTISPropertyInputSourceID) != id else { return }
        previous = current
        TISSelectInputSource(target)
    }

    /// Only if the forced layout is still active, so a manual switch inside the panel sticks.
    static func restore() {
        guard let prev = previous else { return }
        previous = nil
        let current = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        if string(current, kTISPropertyInputSourceID) == Settings.inputSource { TISSelectInputSource(prev) }
    }

    private static func source(_ id: String) -> TISInputSource? {
        let filter = [kTISPropertyInputSourceID: id] as CFDictionary
        let list = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource]
        return list?.first
    }

    private static func string(_ src: TISInputSource, _ key: CFString) -> String? {
        guard let ptr = TISGetInputSourceProperty(src, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(ptr).takeUnretainedValue() as String
    }
}
