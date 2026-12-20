import Foundation
import Testing
import simd
@testable import TidyCore

/// The throw into the Trash: the arc, where the Dock's Trash is, and the paper that crumples.
@Suite struct ShotTests {
    let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)

    @Test func theArcStartsAtTheFileAndEndsInTheCan() {
        for from in [CGPoint(x: 300, y: 700), CGPoint(x: 1400, y: 500), CGPoint(x: 700, y: 120), CGPoint(x: 1000, y: 930)] {
            let s = Shot(from: from, to: CGPoint(x: 1040, y: 50), ceiling: 930)
            let a = s.at(0), b = s.at(s.time)
            #expect(hypot(a.x - from.x, a.y - from.y) < 0.001)
            #expect(hypot(b.x - 1040, b.y - 50) < 0.01)
        }
    }

    @Test func itGoesUpFirstAndComesDownSteeply() {
        let s = Shot(from: CGPoint(x: 260, y: 600), to: CGPoint(x: 1040, y: 50), ceiling: 930)
        #expect(s.start.dy > 0)
        #expect(s.entry > 55)
        // the top is really the top
        let high = stride(from: 0.0, through: s.time, by: 0.005).map { s.at($0).y }.max()!
        #expect(abs(high - s.top) < 1)
        #expect(s.top > 700)
    }

    @Test func itStaysOnTheScreen() {
        for x in stride(from: 40.0, through: 1430, by: 90) {
            for y in stride(from: 90.0, through: 900, by: 90) {
                let s = Shot(from: CGPoint(x: x, y: y), to: CGPoint(x: 1040, y: 50), ceiling: 926)
                #expect(s.top <= 926)
                #expect(s.time >= 0.72 && s.time <= 1.15)
            }
        }
        // a file at the very top still leaves upwards, a little
        let top = Shot(from: CGPoint(x: 300, y: 925), to: CGPoint(x: 1040, y: 50), ceiling: 926)
        #expect(top.top > 925)
    }

    @Test func aFileRightOverTheCanGoesStraightUpAndDown() {
        let s = Shot(from: CGPoint(x: 1040, y: 400), to: CGPoint(x: 1040, y: 50), ceiling: 930)
        #expect(abs(s.at(s.time / 2).x - 1040) < 0.001)
        #expect(s.entry > 89)
    }

    @Test func theWindUpLeansAwayAndHandsOverItsSpeed() {
        let s = Shot(from: CGPoint(x: 300, y: 500), to: CGPoint(x: 1040, y: 50), ceiling: 930), d = 0.2
        #expect(s.windUp(0, seconds: d) == s.from && s.windUp(1, seconds: d) == s.from)
        let mid = s.windUp(0.6, seconds: d)
        #expect(mid.x < 300 && mid.y < 500)
        // the last instant of the wind-up moves as fast as the first of the throw
        let e = 0.0001, a = s.windUp(1 - e, seconds: d)
        #expect(abs((s.from.x - a.x) / (e * d) - s.start.dx) < s.start.dx * 0.01)
        #expect(abs((s.from.y - a.y) / (e * d) - s.start.dy) < s.start.dy * 0.01)
    }

    @Test func theTrashInADockAtTheBottom() {
        let item = CGRect(x: 1010, y: 6, width: 52, height: 56)
        let t = DockTrash(item: item, tile: 45, side: .bottom, screen: screen)
        let icon = try! #require(t.icon)
        #expect(abs(icon.midX - item.midX) < 0.01)
        #expect(item.contains(icon))
        #expect(t.mouth.y > icon.midY && t.mouth.y < icon.maxY)
        #expect(t.lipY! < t.mouth.y)
        #expect(t.ballSize < icon.width * DockTrash.width)
    }

    @Test func theTrashInADockOnTheSide() {
        for (side, x) in [(DockTrash.Side.left, 4.0), (.right, 1410.0)] {
            let t = DockTrash(item: CGRect(x: x, y: 120, width: 56, height: 52), tile: 45, side: side, screen: screen)
            #expect(t.icon != nil)
            #expect(abs(t.mouth.x - (x + 28)) < 0.01)
            // it still drops in from above
            #expect(Shot(from: CGPoint(x: 700, y: 500), to: t.mouth, ceiling: 930).entry > 45)
        }
    }

    @Test func aBiggerDockMeansABiggerBall() {
        let small = DockTrash(item: CGRect(x: 1000, y: 6, width: 52, height: 56), tile: 45, side: .bottom, screen: screen)
        let big = DockTrash(item: CGRect(x: 1000, y: 6, width: 120, height: 124), tile: 45, side: .bottom, screen: screen)
        #expect(big.ballSize > small.ballSize * 1.5)
    }

    @Test func aHiddenDockIsAPlainThrowOffTheEdge() {
        // tucked away, the Dock reports its items just past the edge
        let t = DockTrash(item: CGRect(x: 1010, y: -60, width: 52, height: 56), tile: 45, side: .bottom, screen: screen)
        #expect(t.icon == nil && t.lipY == nil)
        #expect(t.mouth.y < 0 && abs(t.mouth.x - 1036) < 0.01)
        let l = DockTrash(item: CGRect(x: -60, y: 200, width: 56, height: 52), tile: 45, side: .left, screen: screen)
        #expect(l.icon == nil && l.mouth.x < 0 && abs(l.mouth.y - 226) < 0.01)
    }

    @Test func aDockThatWontSayStillGetsAnAim() {
        for side in [DockTrash.Side.bottom, .left, .right] {
            let t = DockTrash(item: nil, tile: 45, side: side, screen: screen)
            #expect(t.icon == nil)
            #expect(!screen.contains(t.mouth))
            #expect(screen.insetBy(dx: -41, dy: -41).contains(t.mouth))
        }
    }

    @Test func paperFoldsButHardlyStretches() {
        for aspect in [0.77, 1.0, 1.78] {
            let p = Paper(aspect: aspect, seed: 5)
            let flat = p.shape(0), ball = p.shape(1)
            #expect(flat.allSatisfy { $0.z == 0 })
            // all of it ends up inside the ball, and not in a heap at the middle
            #expect(ball.allSatisfy { simd_length($0) < p.ball / 2 * 1.12 })
            #expect(ball.filter { simd_length($0) > p.ball / 2 * 0.5 }.count > ball.count * 8 / 10)
            // on all sides: round, whichever way it is turned
            for axis in [SIMD3<Float>(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1)] {
                let along = ball.map { simd_dot($0, axis) }
                #expect(along.max()! > p.ball / 2 * 0.6 && along.min()! < -p.ball / 2 * 0.6)
            }
            // no side of a facet more than a little longer than it was
            for f in p.facets {
                for (a, b) in [(Int(f.x), Int(f.y)), (Int(f.y), Int(f.z)), (Int(f.z), Int(f.x))] {
                    #expect(simd_distance(ball[a], ball[b]) < simd_distance(flat[a], flat[b]) * 1.35)
                }
            }
        }
    }

    @Test func theSameSeedIsTheSameCrumple() {
        #expect(Paper(aspect: 0.8, seed: 3).stages.last! == Paper(aspect: 0.8, seed: 3).stages.last!)
        #expect(Paper(aspect: 0.8, seed: 3).stages.last! != Paper(aspect: 0.8, seed: 4).stages.last!)
    }

    /// Once it is in, it sinks behind the near lip slowly enough to be seen, and all the way.
    @Test func sinksIntoTheCan() {
        let trash = DockTrash(item: CGRect(x: 1000, y: 6, width: 50, height: 50), tile: 50, side: .bottom, screen: CGRect(x: 0, y: 0, width: 1470, height: 956))
        let s = Shot(from: CGPoint(x: 300, y: 600), to: trash.mouth, ceiling: 900, sink: trash.sink)
        var last = s.at(s.time).y
        #expect(abs(last - trash.mouth.y) < 0.01)
        for k in 1...9 {
            let y = s.at(s.time + Shot.sinking * Double(k) / 9).y
            #expect(y < last && last - y < 12)
            last = y
        }
        #expect(last + trash.ballSize / 2 <= trash.lipY! + 0.01)
        #expect(abs(s.at(s.time + 5).y - last) < 0.01)
        // with no can in sight it just leaves the screen
        let away = DockTrash(item: nil, tile: 50, side: .bottom, screen: CGRect(x: 0, y: 0, width: 1470, height: 956))
        let t = Shot(from: CGPoint(x: 300, y: 600), to: away.mouth, ceiling: 900, sink: away.sink)
        #expect(t.at(t.time + 0.1).y < t.at(t.time).y - 50)
    }
}
