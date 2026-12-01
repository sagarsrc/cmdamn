public struct HoverSelectionGate: Equatable, Sendable {
    private var anchorX: Double
    private var anchorY: Double

    public init(x: Double, y: Double) {
        anchorX = x
        anchorY = y
    }

    public mutating func reset(x: Double, y: Double) {
        anchorX = x
        anchorY = y
    }

    /// Accept hover only after real pointer displacement. Rebuilding a view
    /// beneath a stationary cursor must not override keyboard selection.
    public mutating func shouldSelect(x: Double, y: Double, minimumDistance: Double = 2) -> Bool {
        let dx = x - anchorX
        let dy = y - anchorY
        guard dx * dx + dy * dy >= minimumDistance * minimumDistance else { return false }
        anchorX = x
        anchorY = y
        return true
    }
}
