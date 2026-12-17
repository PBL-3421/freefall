import CoreGraphics
import FreefallCore
import Testing
@testable import FreefallClient

@Suite struct DisplayOverviewTests {
    private func display(_ id: UInt32, _ x: Double, _ y: Double, portrait: Bool = false) -> DisplayGeometry {
        DisplayGeometry(id: id, x: x, y: y, widthPt: portrait ? 1080 : 1920,
                        heightPt: portrait ? 1920 : 1080, scale: id == 1 ? 2 : 1)
    }

    @Test func sevenDisplaysWithNegativeOriginsAndGaps() throws {
        let displays = [display(1, 0, 0, portrait: true), display(2, -6000, 0, portrait: true),
                        display(3, -4920, 0, portrait: true), display(4, -3840, -240),
                        display(5, -3840, 840), display(6, -1920, -240), display(7, -1920, 840)]
        let layout = try #require(OverviewLayout(displays))
        #expect(layout.width == 2560)
        #expect(layout.height == 781)
        #expect(layout.tiles.count == 7)
        #expect(layout.target(at: .zero) == nil)
        #expect(layout.target(at: CGPoint(x: 2560, y: 300)) == nil)
        for tile in layout.tiles {
            let r = tile.rect
            let hit = try #require(layout.target(at: CGPoint(x: r.midX, y: r.midY)))
            #expect(hit.id == tile.display.id)
            #expect(tile.display.contains(hit.point.x, hit.point.y))
        }
    }

    @Test func invalidLayouts() {
        let main = display(1, 0, 0)
        #expect(OverviewLayout([]) == nil)
        #expect(OverviewLayout([main, main]) == nil)
        #expect(OverviewLayout([main, display(2, 100, 0)]) == nil)
        #expect(OverviewLayout([main], maxEdge: 0) == nil)
    }

    @Test func verticallyStackedImagesAndSeam() throws {
        let layout = try #require(OverviewLayout([display(1, 0, 0), display(2, 0, -1080)], maxEdge: 16))
        let context = try #require(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8,
                                            bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        func solid(_ value: CGFloat) throws -> CGImage {
            context.setFillColor(gray: value, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
            return try #require(context.makeImage())
        }
        let top = try solid(1), bottom = try solid(0)
        #expect(throws: DisplayOverview.Failure.self) { try layout.render([2: top]) }
        let result = try layout.render([1: bottom, 2: top])
        let data = try #require(result.dataProvider?.data)
        let pixels = try #require(CFDataGetBytePtr(data))
        #expect(pixels[0] == 255)
        #expect(pixels[result.bytesPerRow * 8] == 0)
        #expect(layout.target(at: CGPoint(x: 0, y: 7))?.id == 2)
        #expect(layout.target(at: CGPoint(x: 0, y: 8))?.id == 1)
    }
}
