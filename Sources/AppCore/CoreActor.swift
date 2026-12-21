// The app's state lives on this actor, where the Mac app uses the main actor.
// The WinUI app runs its own UI thread, which never drains Swift's main
// queue, so the engine's side of the app needs an executor of its own.

import Foundation

@globalActor
public actor CoreActor {
    public static let shared = CoreActor()
}

/// Carries a value that is never changed after it is made into a task.
public struct SendableBox<T>: @unchecked Sendable {
    public let value: T
    public init(_ value: T) { self.value = value }
}
