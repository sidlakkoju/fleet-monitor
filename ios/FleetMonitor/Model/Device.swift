/// What to call this device in messages.
enum Device {
    #if os(macOS)
    static let name = "Mac"
    static let system = "macOS"
    static let isPhone = false
    #else
    static let name = "iPhone"
    static let system = "iOS"
    static let isPhone = true
    #endif
}
