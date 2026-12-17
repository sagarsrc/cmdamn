/// Remembers catalog identities for the lifetime of an observation session.
/// Temporary discovery gaps must not turn existing windows into new arrivals.
public struct NewWindowAdoption {
    private struct Identity: Hashable {
        let id: UInt32
        let pid: Int32
        let session: String?

        init(_ window: WindowItem) {
            id = window.id
            pid = window.processIdentifier
            session = window.sessionIdentifier
        }
    }

    private var known: Set<Identity>?

    public init() {}

    public mutating func newArrivals(in windows: [WindowItem]) -> [WindowItem] {
        let identities = Set(windows.map(Identity.init))
        guard let known else {
            self.known = identities
            return []
        }
        self.known = known.union(identities)
        return windows.filter { !known.contains(Identity($0)) }
    }

    public mutating func reset() { known = nil }
}
