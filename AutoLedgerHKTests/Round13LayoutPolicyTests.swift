import XCTest
@testable import AutoLedgerHK

/// Round13：版面政策常數守衛。
/// readable width 上限必須大過 Duo 內屏（約 669pt）同所有 iPhone
/// 直向闊度，保證封頂只影響 iPad，唔會收窄 Wong 部機嘅版面；
/// 同時要細過 iPad 直向闊度（820pt 起），封頂先至有作用。
final class Round13LayoutPolicyTests: XCTestCase {

    func testReadableMaxWidthLeavesPhoneAndDuoUntouched() {
        XCTAssertGreaterThan(Theme.readableMaxWidth, 669,
                             "readable 上限細過 Duo 內屏會收窄 Wong 部機版面")
        XCTAssertGreaterThan(Theme.readableMaxWidth, 440,
                             "readable 上限細過 Pro Max 闊度會收窄手機版面")
    }

    func testReadableMaxWidthCapsIPad() {
        XCTAssertLessThan(Theme.readableMaxWidth, 820,
                          "readable 上限大過 iPad 直向闊度就封唔到頂")
    }
}
