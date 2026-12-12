import XCTest
@testable import AutoLedgerHK

/// Round17：深／淺模式對比守衛（WCAG 2.x AA）。
/// 主題係固定深啡底，細字（caption／subheadline）最少 4.5:1；
/// 實心掣底上面嘅白字／奶油字同樣 4.5:1；掣底同卡底嘅邊界
/// 最少 3:1。改色板之前先跑呢度，唔好再跌返去改前水平：
/// 白字 on accent 3.00:1、secondary on cardLight 4.18:1、
/// 白字 on 收入綠 1.74:1。
final class Round17ContrastTests: XCTestCase {

    private let white: Theme.RGB = (1, 1, 1)
    private let black: Theme.RGB = (0, 0, 0)

    private func assertContrast(
        _ foreground: Theme.RGB,
        on background: Theme.RGB,
        atLeast minimum: Double = 4.5,
        _ message: String
    ) {
        let ratio = Theme.contrastRatio(foreground, on: background)
        XCTAssertGreaterThanOrEqual(
            ratio, minimum,
            "\(message)：對比得 \(String(format: "%.2f", ratio)):1，低過 \(minimum):1")
    }

    func testContrastRatioSanity() {
        XCTAssertEqual(Theme.contrastRatio(black, on: white), 21, accuracy: 0.01)
        XCTAssertEqual(Theme.contrastRatio(white, on: white), 1, accuracy: 0.01)
        XCTAssertEqual(
            Theme.contrastRatio(Theme.textRGB, on: Theme.cardRGB),
            Theme.contrastRatio(Theme.cardRGB, on: Theme.textRGB),
            accuracy: 0.001)
    }

    /// 主要／次要文字同語意色喺三種深底上面都要過 AA 細字。
    func testTextColorsOnDarkSurfaces() {
        let surfaces: [(String, Theme.RGB)] = [
            ("background", Theme.backgroundRGB),
            ("card", Theme.cardRGB),
            ("cardLight", Theme.cardLightRGB)
        ]
        let foregrounds: [(String, Theme.RGB)] = [
            ("text", Theme.textRGB),
            ("secondaryText", Theme.secondaryTextRGB),
            ("accent", Theme.accentRGB),
            ("expense", Theme.expenseRGB),
            ("income", Theme.incomeRGB),
            ("transfer", Theme.transferRGB),
            ("heroCaption", Theme.heroCaptionRGB)
        ]
        for (foregroundName, foreground) in foregrounds {
            for (surfaceName, surface) in surfaces {
                assertContrast(foreground, on: surface,
                               "\(foregroundName) on \(surfaceName)")
            }
        }
    }

    /// hero 漸變兩端係全 app 最光嘅深底，secondary 同
    /// heroCaption 喺上面都要過 AA。
    func testSecondaryAndCaptionOnHeroGradientEnds() {
        for (name, hero) in [("heroBrown", Theme.heroBrownRGB),
                             ("heroBlue", Theme.heroBlueRGB)] {
            assertContrast(Theme.secondaryTextRGB, on: hero,
                           "secondaryText on \(name)")
            assertContrast(Theme.heroCaptionRGB, on: hero,
                           "heroCaption on \(name)")
            assertContrast(Theme.textRGB, on: hero,
                           "text on \(name)")
        }
    }

    /// 實心 accent 掣底：白字同奶油字都要過 AA，掣底本身
    /// 同卡底要有最少 3:1 邊界，唔好融埋一齊。
    func testAccentFillButtonContrast() {
        assertContrast(white, on: Theme.accentFillRGB, "白字 on accentFill")
        assertContrast(Theme.textRGB, on: Theme.accentFillRGB,
                       "奶油字 on accentFill")
        assertContrast(Theme.accentFillRGB, on: Theme.cardRGB,
                       atLeast: 3.0, "accentFill 邊界 on card")
        assertContrast(Theme.accentFillRGB, on: Theme.backgroundRGB,
                       atLeast: 3.0, "accentFill 邊界 on background")
    }

    /// 方向色實心底（儲存掣／方向揀選器）用黑字；accent
    /// 實心底（日曆今日格）都係黑字，全部要過 AA。
    func testBlackTextOnDirectionAndAccentFills() {
        assertContrast(black, on: Theme.expenseRGB, "黑字 on expense")
        assertContrast(black, on: Theme.incomeRGB, "黑字 on income")
        assertContrast(black, on: Theme.transferRGB, "黑字 on transfer")
        assertContrast(black, on: Theme.accentRGB, "黑字 on accent")
    }

    /// accentLight 字喺 accent 0.22 半透明底（訂閱分類 chip
    /// 揀中狀態，底下係 cardLight）上面要過 AA；accent 本身
    /// 喺嗰度得 3.88:1，唔可以攞嚟做細字。
    func testAccentLightOnAccentTint() {
        func blend(_ foreground: Theme.RGB, alpha: Double,
                   over background: Theme.RGB) -> Theme.RGB {
            (foreground.red * alpha + background.red * (1 - alpha),
             foreground.green * alpha + background.green * (1 - alpha),
             foreground.blue * alpha + background.blue * (1 - alpha))
        }
        let tintOnCardLight = blend(Theme.accentRGB, alpha: 0.22,
                                    over: Theme.cardLightRGB)
        assertContrast(Theme.accentLightRGB, on: tintOnCardLight,
                       "accentLight on accent 0.22 tint / cardLight")
        let tintOnCard = blend(Theme.accentRGB, alpha: 0.18,
                               over: Theme.cardRGB)
        assertContrast(Theme.accentRGB, on: tintOnCard,
                       "accent on accent 0.18 tint / card")
    }

    /// Widget 淺色底（約 #F2F2F7）上面嘅 caption 色。Widget
    /// target 冇共用 Theme，色值喺 AutoLedgerWidget.swift，
    /// 改嗰邊記得同步呢度。
    func testWidgetLightModeCaptionColors() {
        let lightSurface: Theme.RGB = (242.0 / 255.0, 242.0 / 255.0, 247.0 / 255.0)
        let widgetAccentLight: Theme.RGB = (0, 102.0 / 255.0, 204.0 / 255.0)
        let widgetPendingLight: Theme.RGB = (168.0 / 255.0, 91.0 / 255.0, 0)
        assertContrast(widgetAccentLight, on: lightSurface,
                       "widget accent（淺色）on 淺底")
        assertContrast(widgetPendingLight, on: lightSurface,
                       "widget 待確認橙（淺色）on 淺底")
    }
}
