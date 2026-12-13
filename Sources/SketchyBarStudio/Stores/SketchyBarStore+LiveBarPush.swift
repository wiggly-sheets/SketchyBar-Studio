import Foundation

extension SketchyBarStore {
    func requestLiveBarPush(structuredOnly: Bool) {
        liveBarPushCoordinator.requestLiveBarPush(structuredOnly: structuredOnly)
    }

    func requestLiveBarSettingsPush() {
        liveBarPushCoordinator.requestLiveBarSettingsPush()
    }

    func confirmLiveBarPush() {
        liveBarPushCoordinator.confirmLiveBarPush()
    }

    func cancelLiveBarPush() {
        liveBarPushCoordinator.cancelLiveBarPush()
    }

    func restoreLiveBar() {
        liveBarPushCoordinator.restoreLiveBar()
    }

    func clearLiveBarKnownValues() {
        liveBarPushCoordinator.clearLiveBarKnownValues()
    }

    func scheduleLiveBarPush() {
        liveBarPushCoordinator.scheduleLiveBarPush()
    }
}
