/// Decides whether a press of Fn was a tap of its own or a part of a combination such as Fn+F5.
public struct FnTap {
    /// Longer is holding, not tapping.
    static let longest = 0.4
    private var downAt: Double?

    public init() {}

    public mutating func down(at time: Double) { downAt = time }

    /// Another modifier joined: this is a combination.
    public mutating func cancel() { downAt = nil }

    /// `sinceOtherInput`: seconds since the last key or click. True means switch the language.
    public mutating func up(at time: Double, sinceOtherInput: Double) -> Bool {
        guard let start = downAt else { return false }
        downAt = nil
        let held = time - start
        return held <= Self.longest && sinceOtherInput > held
    }
}
