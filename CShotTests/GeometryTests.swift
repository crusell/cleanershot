import Testing
import CoreGraphics

struct GeometryTests {
    @Test func displayLocalRectOnPrimary() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let sel = CGRect(x: 100, y: 800, width: 200, height: 100) // near top in Cocoa space
        #expect(Geometry.displayLocalRect(sel, screenFrame: screen) == CGRect(x: 100, y: 82, width: 200, height: 100))
    }

    @Test func displayLocalRectOnSecondaryLeftAbove() {
        let screen = CGRect(x: -1920, y: 982, width: 1920, height: 1080)
        let sel = CGRect(x: -1900, y: 2000, width: 50, height: 40)
        #expect(Geometry.displayLocalRect(sel, screenFrame: screen) == CGRect(x: 20, y: 22, width: 50, height: 40))
    }

    @Test func pixelRectOnRetinaSecondary() {
        let screen = CGRect(x: -1920, y: 982, width: 1920, height: 1080)
        let sel = CGRect(x: -1900, y: 2000, width: 50, height: 40)
        #expect(Geometry.pixelRect(sel, screenFrame: screen, pixelWidth: 3840) == CGRect(x: 40, y: 44, width: 100, height: 80))
        #expect(Geometry.pixelRect(screen, screenFrame: screen, pixelWidth: 1920) == CGRect(x: 0, y: 0, width: 1920, height: 1080))
    }

    @Test func cgToCocoa() {
        let cg = CGRect(x: 10, y: 0, width: 300, height: 200) // window at top of primary
        #expect(Geometry.cocoaRect(fromCG: cg, primaryHeight: 982) == CGRect(x: 10, y: 782, width: 300, height: 200))
    }

    @Test func rectFromPointsNormalizes() {
        #expect(Geometry.rect(from: CGPoint(x: 50.4, y: 10), to: CGPoint(x: 10, y: 60.6)) == CGRect(x: 10, y: 10, width: 41, height: 51))
    }

    @Test func evenPixels() {
        #expect(Geometry.evenPixels(100.5, scale: 2) == 200)
        #expect(Geometry.evenPixels(33.3, scale: 1) == 32)
        #expect(Geometry.evenPixels(0, scale: 2) == 2)
    }
}
