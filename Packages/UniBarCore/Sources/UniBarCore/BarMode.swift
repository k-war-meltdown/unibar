/// How strongly UniBar keeps the two native bars away.
public enum BarMode: String, Codable, Sendable {
    case native     // macOS as it was
    case unified    // both bars on Apple's own auto-hide
    case enhanced   // plus long Dock delays and the pointer guard
}
