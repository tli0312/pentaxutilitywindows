// The tools' models, made once at start.

import Foundation

@CoreActor
public enum ToolModels {
    public private(set) static var liveView: LiveViewModel?

    static func all(_ session: Session) -> [CorePart] {
        let live = LiveViewModel(session: session)
        liveView = live
        return [live]
    }
}
