import Foundation
import FreefallCore
import Testing
@testable import FreefallClient

@Suite struct WindowZoomTests {
    let activity = ZoomWindow(id: 42, pid: 7, name: "Activity Monitor",
                              bounds: CGRect(x: -1800, y: 900, width: 900, height: 600))

    @Test func identifiesNamedWindowWithoutZoomWords() {
        let other = ZoomWindow(id: 99, pid: 8, name: "Mail", bounds: activity.bounds)
        let request = "Describe all seven screens and then close the activity monitor."
        #expect(ZoomWindow.matches(request, in: [other, activity]).map(\.id) == [42])
        #expect(ZoomWindow.matches("Read my email", in: [other]).isEmpty)
        #expect(ZoomWindow.matches("Compare Mail and Activity Monitor", in: [other, activity]).count == 2)
        #expect(ZoomWindow.matches(request, in: [activity, activity]).count == 2)
    }

    @Test func explicitCloseRequiresOptInAndOwnedDriveOverview() {
        var cfg = SessionConfig()
        cfg.ownerToken = "fixture"
        cfg.mode = .drive
        cfg.driveConsent = true
        cfg.allDisplays = true
        cfg.adaptiveZoom = true
        #expect(!cfg.permitsExplicitClose)
        cfg.allowExplicitWindowClose = true
        #expect(cfg.permitsExplicitClose)
        cfg.mode = .guide
        #expect(!cfg.permitsExplicitClose)
        cfg.mode = .drive
        cfg.adaptiveZoom = false
        #expect(!cfg.permitsExplicitClose)
        cfg.adaptiveZoom = true
        cfg.ownerToken = nil
        #expect(!cfg.permitsExplicitClose)
    }

    @Test func cropsToWindowOnLowerMonitor() throws {
        let screens = [
            DisplayGeometry(id: 1, x: -1920, y: -240, widthPt: 1920, heightPt: 1080, scale: 1),
            DisplayGeometry(id: 2, x: -1920, y: 840, widthPt: 1920, heightPt: 1080, scale: 1),
            DisplayGeometry(id: 3, x: 0, y: 0, widthPt: 1080, heightPt: 1920, scale: 2)
        ]
        let layout = try #require(OverviewLayout(screens, maxEdge: 1500))
        let box = try #require(activity.region(layout))
        #expect(box == [54, 564, 462, 312])
        let region = try #require(DetailRegion(.inspect(x: box[0], y: box[1], w: box[2], h: box[3]), layout: layout))
        #expect(region.display.id == 2)
        #expect(region.width == 924 && region.height == 624)
    }
}
