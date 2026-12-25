/// What to call this device in messages.
enum Device {
    #if os(macOS)
    static let name = "Mac"
    static let system = "macOS"
    #else
    static let name = "iPhone"
    static let system = "iOS"
    #endif
}
