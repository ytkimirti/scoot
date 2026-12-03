import XCTest
@testable import Scoot

struct Item: Positionable, Equatable {
    var frame: CGRect
}

func reduceCrowding(_ items: [Item]) -> [Item] {
    items.reducingCrowding(intersectionThreshold: 0.1, paddingX: 0, paddingY: 10)
}

class PositionableTests: XCTestCase {

    func testNoItemsRemovedWhenFramesAreNotCloseEnough()  {
        var items = [Item]()

        XCTAssertEqual(reduceCrowding(items), items)

        items = [Item(frame: .zero)]

        XCTAssertEqual(reduceCrowding(items), items)

        items = [
            Item(frame: CGRect(origin: .zero, size: CGSize(width: 10, height: 10))),
            Item(frame: CGRect(origin: CGPoint(x: 20, y: 20), size: CGSize(width: 10, height: 10))),
        ]

        XCTAssertEqual(reduceCrowding(items), items)

        items = [
            Item(frame: CGRect(origin: .zero, size: CGSize(width: 10, height: 10))),
            Item(frame: CGRect(origin: CGPoint(x: 20, y: 20), size: CGSize(width: 10, height: 10))),
            Item(frame: CGRect(origin: CGPoint(x: 40, y: 40), size: CGSize(width: 10, height: 10))),
        ]

        XCTAssertEqual(reduceCrowding(items), items)
    }

    func testItemsWithDuplicateFramesRemoved() {
        let item = Item(frame: CGRect(origin: CGPoint(x: 2, y: 4), size: CGSize(width: 10, height: 10)))

        XCTAssertEqual(reduceCrowding([item, item, item, item, item]), [item])
        XCTAssertEqual(reduceCrowding([item, item, item, item]), [item])
        XCTAssertEqual(reduceCrowding([item, item, item]), [item])
        XCTAssertEqual(reduceCrowding([item, item, item]), [item])
        XCTAssertEqual(reduceCrowding([item, item]), [item])
        XCTAssertEqual(reduceCrowding([item]), [item])

        let other = Item(frame: .zero)

        XCTAssertEqual(reduceCrowding([item, other, item, item, item, item]), [item, other])
        XCTAssertEqual(reduceCrowding([item, other, item, item, item]), [item, other])
        XCTAssertEqual(reduceCrowding([item, other, item, item]), [item, other])
        XCTAssertEqual(reduceCrowding([item, other, item, item]), [item, other])
        XCTAssertEqual(reduceCrowding([item, other, item]), [item, other])
        XCTAssertEqual(reduceCrowding([item, other]), [item, other])

        XCTAssertEqual(reduceCrowding([other, item, item, item, item, item]), [other, item])
    }

    func testItemsNotRemovedWhenFramesOverlapLessThanTenPercent() {
        let size = CGSize(width: 10, height: 10)

        let a = Item(frame: CGRect(origin: .zero, size: size))
        let b = Item(frame: CGRect(origin: CGPoint(x: 9, y: 9), size: size))

        let items = [a, b]

        let percentageOverlapping = a.frame.percentageOverlapping(b.frame)

        XCTAssertGreaterThan(percentageOverlapping, 0)
        XCTAssertLessThan(percentageOverlapping, 0.1)

        XCTAssertEqual(reduceCrowding(items), items)
    }

    func testLargerItemsRemovedWhenFramesOverlapCompletely() {
        let size = CGSize(width: 10, height: 10)

        let a0 = Item(frame: CGRect(origin: .zero, size: size + CGSize(width: 1, height: 1)))
        let a1 = Item(frame: CGRect(origin: .zero, size: size + CGSize(width: 0, height: 0)))

        let b0 = Item(frame: CGRect(origin: .zero, size: size + CGSize(width: 0, height: 0)))
        let b1 = Item(frame: CGRect(origin: .zero, size: size + CGSize(width: 1, height: 1)))

        let overlap0 = a0.frame.percentageOverlapping(b0.frame)

        XCTAssertEqual(overlap0, 1.0)

        XCTAssertEqual(reduceCrowding([a0, b0]), [b0])
        XCTAssertEqual(reduceCrowding([b0, a0]), [b0])

        let overlap1 = a1.frame.percentageOverlapping(b1.frame)

        XCTAssertEqual(overlap1, 1.0)

        XCTAssertEqual(reduceCrowding([a1, b1]), [a1])
        XCTAssertEqual(reduceCrowding([b1, a1]), [a1])
    }

    func testSmallerItemsRemovedWhenFramesOverlapAtLeastTenPercent() {
        let size = CGSize(width: 10, height: 10)

        let a0 = Item(frame: CGRect(origin: .zero, size: size + CGSize(width: 1, height: 1)))
        let a1 = Item(frame: CGRect(origin: .zero, size: size + CGSize(width: 0, height: 0)))

        let b0 = Item(frame: CGRect(origin: CGPoint(x: 6.5, y: 6.5), size: size + CGSize(width: 0, height: 0)))
        let b1 = Item(frame: CGRect(origin: CGPoint(x: 6.5, y: 6.5), size: size + CGSize(width: 1, height: 1)))

        let overlap0 = a0.frame.percentageOverlapping(b0.frame)

        XCTAssertGreaterThan(overlap0, 0)
        XCTAssertGreaterThanOrEqual(overlap0, 0.1)

        XCTAssertEqual(reduceCrowding([a0, b0]), [a0])
        XCTAssertEqual(reduceCrowding([b0, a0]), [a0])

        let overlap1 = a1.frame.percentageOverlapping(b1.frame)

        XCTAssertGreaterThan(overlap1, 0)
        XCTAssertGreaterThanOrEqual(overlap1, 0.1)

        XCTAssertEqual(reduceCrowding([a1, b1]), [b1])
        XCTAssertEqual(reduceCrowding([b1, a1]), [b1])
    }

    func testItemsRemovedWhenPaddedFrameOverlaps() {
        let smaller = CGSize(width: 10, height: 10)
        let bigger = CGSize(width: 10.5, height: 10.5)

        let a = Item(frame: CGRect(origin: CGPoint(x: 0, y: 0), size: smaller))
        let b = Item(frame: CGRect(origin: CGPoint(x: 0, y: 11), size: bigger))

        XCTAssertFalse(a.frame.intersects(b.frame))

        XCTAssertEqual(reduceCrowding([a, b]), [b])
        XCTAssertEqual(reduceCrowding([b, a]), [b])
    }

    func testAlternatingItemsRemovedWhenPaddedFramesOverlap() {
        let size = CGSize(width: 10, height: 10)

        let a = Item(frame: CGRect(origin: CGPoint(x: 0, y: 0), size: size))
        let b = Item(frame: CGRect(origin: CGPoint(x: 0, y: 10), size: size))
        let c = Item(frame: CGRect(origin: CGPoint(x: 0, y: 20), size: size))
        let d = Item(frame: CGRect(origin: CGPoint(x: 0, y: 30), size: size))
        let e = Item(frame: CGRect(origin: CGPoint(x: 0, y: 40), size: size))
        let f = Item(frame: CGRect(origin: CGPoint(x: 0, y: 50), size: size))
        let g = Item(frame: CGRect(origin: CGPoint(x: 0, y: 60), size: size))
        let h = Item(frame: CGRect(origin: CGPoint(x: 0, y: 70), size: size))

        XCTAssertEqual(reduceCrowding([a, b]), [a])
        XCTAssertEqual(reduceCrowding([a, b, c]), [a, c])
        XCTAssertEqual(reduceCrowding([a, b, c, d]), [a, c])
        XCTAssertEqual(reduceCrowding([a, b, c, d, e]), [a, c, e])
        XCTAssertEqual(reduceCrowding([a, b, c, d, e, f]), [a, c, e])
        XCTAssertEqual(reduceCrowding([a, b, c, d, e, f, g]), [a, c, e, g])
        XCTAssertEqual(reduceCrowding([a, b, c, d, e, f, g, h]), [a, c, e, g])

        XCTAssertEqual(reduceCrowding([h, g, f, e, d, c, b, a]), [h, f, d, b])
        XCTAssertEqual(reduceCrowding([h, g, f, e, d, c, b]), [h, f, d, b])
        XCTAssertEqual(reduceCrowding([h, g, f, e, d, c]), [h, f, d])
        XCTAssertEqual(reduceCrowding([h, g, f, e, d]), [h, f, d])
        XCTAssertEqual(reduceCrowding([h, g, f, e]), [h, f])
        XCTAssertEqual(reduceCrowding([h, g, f]), [h, f])
        XCTAssertEqual(reduceCrowding([h, g]), [h])

        XCTAssertEqual(reduceCrowding([a, h, b, g, c, f, d, e]), [a, h, c, f])
        XCTAssertEqual(reduceCrowding([a, h, g, b, c, f, e, d]), [a, h, c, f])
    }

    func testComplexCrowdingScenarios() {
        let a = Item(frame: CGRect(origin: .zero, size: CGSize(width: 1, height: 1)))
        let b = Item(frame: CGRect(origin: .zero, size: CGSize(width: 1, height: 1)))

        let c = Item(frame: CGRect(origin: CGPoint(x: -1, y: 4), size: CGSize(width: 8, height: 8)))
        let d = Item(frame: CGRect(origin: CGPoint(x: -1, y: 4), size: CGSize(width: 8, height: 8)))

        let e = Item(frame: CGRect(origin: CGPoint(x: -9, y: 9), size: CGSize(width: 2, height: 2)))
        let f = Item(frame: CGRect(origin: CGPoint(x: -9, y: 9), size: CGSize(width: 2, height: 2)))

        let g = Item(frame: CGRect(origin: CGPoint(x: -9, y: 9), size: CGSize(width: 4, height: 4)))
        let h = Item(frame: CGRect(origin: CGPoint(x: -9, y: 9), size: CGSize(width: 4, height: 4)))

        XCTAssertEqual(reduceCrowding([a]), [a])

        XCTAssertEqual(reduceCrowding([a, c]), [c])

        XCTAssertEqual(reduceCrowding([a, c, e]), [c, e])

        XCTAssertEqual(reduceCrowding([a, b, c, d, e, f]), [c, e])

        XCTAssertEqual(reduceCrowding([a, b, c, d, e, f, g, h]), [c, e])

        XCTAssertEqual(reduceCrowding([a, b, a, b, c, d, c, d, e, f, e, f, g, h, g, h]), [c, e])

        XCTAssertEqual(reduceCrowding([a, b, b, a, c, d, d, c, e, f, f, e, g, h, h, g]), [c, e])
    }

}

class LabelPlacementTests: XCTestCase {

    let labelSize = CGSize(width: 30, height: 20)

    func element(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, control: Bool = true) -> Accessibility.Element {
        Accessibility.Element(
            role: control ? "AXButton" : "AXGroup", subrole: nil, title: nil, description: nil,
            valueDescription: nil, enabled: true, isControl: control,
            screen: NSScreen.screens[0], frame: CGRect(x: x, y: y, width: width, height: height)
        )
    }

    func place(_ elements: [Accessibility.Element]) -> [CGRect] {
        Accessibility.placeLabels(elements, labelSize: labelSize).map { $0.frame }
    }

    func testACardWrappingItsLinkGetsOneLabel() {
        let card = element(100, 100, 292, 141)
        let link = element(101, 104, 290, 134)
        XCTAssertEqual(place([card, link]), [link.frame])
    }

    func testAPressableGroupInsideAControlIsDropped() {
        let tab = element(100, 100, 106, 38)
        let group = element(100, 101, 106, 36, control: false)
        XCTAssertEqual(place([group, tab]), [tab.frame])
    }

    func testAControlBeatsAPressableWithTheSameFrame() {
        let cell = element(100, 100, 337, 53)
        let group = element(100, 100, 337, 53, control: false)
        XCTAssertEqual(place([group, cell]), [cell.frame])
    }

    func testAButtonInsideARowKeepsItsLabelAwayFromTheRowsEdge() {
        let row = element(100, 100, 400, 40)
        let button = element(450, 108, 24, 24)
        let placed = place([row, button])
        XCTAssertEqual(placed.count, 2)
        XCTAssertTrue(placed.contains(row.frame) && placed.contains(button.frame))
    }

    func testASidebarTabUnderAWideRowKeepsItsLabel() {
        let row = element(572, 100, 515, 69)
        let tab = element(582, 120, 120, 26, control: false)
        let placed = Accessibility.placeLabels([row, tab], labelSize: labelSize)
        XCTAssertEqual(placed.count, 2)
        let rowLabel = placed.first { $0.frame == row.frame }!.labelCentre!
        XCTAssertFalse(tab.frame.insetBy(dx: -labelSize.width / 2, dy: 0).contains(rowLabel))
    }

    func testNeighbouringIconsBothKeepLabels() {
        let icons = (0..<4).map { element(100 + CGFloat($0) * 23, 100, 22, 22) }
        XCTAssertEqual(place(icons).count, 4)
    }

    func testTouchingRowsAllKeepLabels() {
        let rows = (0..<6).map { element(100, 100 + CGFloat($0) * 28, 349, 28, control: false) }
        XCTAssertEqual(place(rows).count, 6)
    }

    func testLabelsComeInReadingOrder() {
        let bottom = element(100, 100, 50, 30)
        let topRight = element(300, 500, 50, 30)
        let topLeft = element(100, 500, 50, 30)
        XCTAssertEqual(place([bottom, topRight, topLeft]), [topLeft.frame, topRight.frame, bottom.frame])
    }

}

class ScreenTextMatchTests: XCTestCase {

    func line(_ text: String, x: CGFloat, y: CGFloat) -> ScreenText.Line {
        var words = [ScreenText.Word]()
        var offset = 0, left = x
        for word in text.split(separator: " ", omittingEmptySubsequences: false) {
            let width = CGFloat(word.count) * 10
            words.append(ScreenText.Word(range: offset..<offset + word.count, frame: CGRect(x: left, y: y, width: width, height: 20)))
            offset += word.count + 1
            left += width + 10
        }
        return ScreenText.Line(text: text, words: words)
    }

    func testRepeatsInOneWordAreOneMatch() {
        XCTAssertEqual(ScreenText.matches(of: "a", in: [line("banana", x: 0, y: 0)]).count, 1)
    }

    func testTurkishDotlessIMatchesI() {
        XCTAssertEqual(ScreenText.matches(of: "cikis", in: [line("Çıkış yap", x: 0, y: 0)]).count, 1)
        XCTAssertEqual(ScreenText.matches(of: "kapı", in: [line("KAPI", x: 0, y: 0)]).count, 1)
    }

    func testMatchCoversTheWordsItSpans() {
        let found = ScreenText.matches(of: "lo wo", in: [line("hello world", x: 0, y: 0)])
        XCTAssertEqual(found, [CGRect(x: 0, y: 0, width: 110, height: 20)])
    }

    func testReadingOrderTopRowFirstThenLeftToRight() {
        // Same visual row with slightly different centres, and a row below.
        let lines = [line("go", x: 300, y: 100), line("go", x: 0, y: 103), line("go", x: 50, y: 40)]
        XCTAssertEqual(ScreenText.matches(of: "go", in: lines).map(\.minX), [0, 300, 50])
    }

    func testOutsideVisibleAreaIsDropped() {
        let lines = [line("Edit", x: 0, y: 1000), line("Edit", x: 0, y: 100)]
        let found = ScreenText.matches(of: "edit", in: lines, within: [CGRect(x: 0, y: 0, width: 500, height: 900)])
        XCTAssertEqual(found.map(\.minY), [100])
    }

}
