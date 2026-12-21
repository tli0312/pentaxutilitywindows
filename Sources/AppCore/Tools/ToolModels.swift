// The tools' models, made once at start, in the order the Mac's
// CameraSession makes them.

import Foundation

@CoreActor
public enum ToolModels {
    public private(set) static var liveView: LiveViewModel?
    public private(set) static var viewer: ViewerModel?

    static func all(_ session: Session) -> [CorePart] {
        let live = LiveViewModel(session: session)
        liveView = live
        let hotPixels = HotPixelModel(session: session)
        let dust = DustCheckModel(session: session)
        let photoInfo = PhotoInfoModel(session: session)
        let health = HealthLogModel(session: session, hotPixels: hotPixels, dust: dust)
        let star = StarFocusModel(session: session)
        let film = FilmScanModel(session: session)
        let fineTune = FineTuneModel(session: session)
        let lensTest = LensTestModel(session: session)
        let stack = FocusStackModel(session: session)
        let pixelShift = PixelShiftModel(session: session)
        let viewer = ViewerModel(session: session)
        self.viewer = viewer
        return [live, hotPixels, dust, photoInfo, health, star, film, fineTune, lensTest, stack, pixelShift, viewer]
    }
}
