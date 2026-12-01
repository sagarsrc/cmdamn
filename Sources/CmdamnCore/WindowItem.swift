import Foundation

public struct WindowItem: Identifiable, Hashable, Sendable {
    public let id: UInt32
    public let processIdentifier: Int32
    public let applicationName: String
    public let title: String
    public let lastSeenOrder: Int
    public let sessionIdentifier: String?
    /// Native WindowServer identity, stable while the source app window lives.
    public let windowNumber: UInt32?

    public init(
        id: UInt32,
        processIdentifier: Int32,
        applicationName: String,
        title: String,
        lastSeenOrder: Int,
        sessionIdentifier: String? = nil,
        windowNumber: UInt32? = nil
    ) {
        self.id = id
        self.processIdentifier = processIdentifier
        self.applicationName = applicationName
        self.title = title
        self.lastSeenOrder = lastSeenOrder
        self.sessionIdentifier = sessionIdentifier
        self.windowNumber = windowNumber
    }
}
