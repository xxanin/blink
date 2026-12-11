import Carbon

enum InputSource {
    struct Layout {
        let id: String
        let name: String
    }

    static var available: [Layout] {
        let filter = [kTISPropertyInputSourceIsSelectCapable: true] as CFDictionary
        let list = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource] ?? []
        return list.compactMap { source in
            guard let category = string(source, kTISPropertyInputSourceCategory),
                  category == (kTISCategoryKeyboardInputSource as String),
                  let id = string(source, kTISPropertyInputSourceID),
                  let name = string(source, kTISPropertyLocalizedName) else { return nil }
            return Layout(id: id, name: name)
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

    // Only while the forced layout is still active, so a manual switch inside the panel sticks.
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

    private static func string(_ source: TISInputSource, _ key: CFString) -> String? {
        guard let ptr = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(ptr).takeUnretainedValue() as String
    }
}
