import XCTest
@testable import AutoLedgerHK

/// A11y Round4：VoiceOver／Dynamic Type／對比／五尺寸審計守衛。
/// 對比全部用 Theme.contrastRatio 實計（WCAG AA 細字 4.5:1），
/// 唔靠人眼估。Widget／Watch target 冇共用 Theme，色值抄
/// 嗰邊檔案，改嗰邊記得同步呢度（同 Round17 先例一致）。
final class AccessibilityRound4Tests: XCTestCase {

    private func blend(_ foreground: Theme.RGB, alpha: Double,
                       over background: Theme.RGB) -> Theme.RGB {
        (foreground.red * alpha + background.red * (1 - alpha),
         foreground.green * alpha + background.green * (1 - alpha),
         foreground.blue * alpha + background.blue * (1 - alpha))
    }

    private func assertContrast(_ foreground: Theme.RGB,
                                on background: Theme.RGB,
                                atLeast minimum: Double = 4.5,
                                _ message: String) {
        let ratio = Theme.contrastRatio(foreground, on: background)
        XCTAssertGreaterThanOrEqual(
            ratio, minimum,
            "\(message)：對比得 \(String(format: "%.2f", ratio)):1，低過 \(minimum):1")
    }

    /// ChipView：分類色字 on 同色 chipTintOpacity tint / card。
    /// 改前 0.18：娛樂 4.20、醫療 4.43、雜費 4.39，全部唔過。
    /// 色值抄 Theme.categoryColor，改嗰邊記得同步。
    func testChipCategoryColorsOnTint() {
        let categories: [(String, Theme.RGB)] = [
            ("dining", (0.98, 0.60, 0.25)),
            ("transport/accent", Theme.accentRGB),
            ("supermarket", (0.45, 0.85, 0.35)),
            ("convenience", (0.30, 0.80, 0.55)),
            ("shopping", (0.95, 0.45, 0.70)),
            ("entertainment", (0.65, 0.45, 0.98)),
            ("medical", (0.95, 0.40, 0.40)),
            ("home", (0.85, 0.70, 0.30)),
            ("education", (0.35, 0.80, 0.85)),
            ("misc/other", Theme.secondaryTextRGB),
            ("clothing", (0.90, 0.55, 0.85)),
            ("subscription", (0.55, 0.55, 0.98)),
            ("social", (0.98, 0.75, 0.35)),
            ("beauty", (0.98, 0.50, 0.60)),
            ("salary/income", Theme.incomeRGB)
        ]
        for (name, rgb) in categories {
            let tint = blend(rgb, alpha: Theme.chipTintOpacity,
                             over: Theme.cardRGB)
            assertContrast(rgb, on: tint, "chip \(name) on tint/card")
        }
    }

    /// 紅字 on 紅 tint：垃圾桶／全部移去垃圾桶（紅 0.12 tint /
    /// cardLight）同欠款 badge（expense 0.14 tint / card）。
    /// 系統紅改前得 4.00:1，expense 本身約 4.46:1。
    func testExpenseLightOnRedTints() {
        let systemRed: Theme.RGB = (1.0, 69.0 / 255.0, 58.0 / 255.0)
        assertContrast(Theme.expenseLightRGB,
                       on: blend(systemRed, alpha: 0.12,
                                 over: Theme.cardLightRGB),
                       "expenseLight on red 0.12 tint/cardLight")
        assertContrast(Theme.expenseLightRGB,
                       on: blend(Theme.expenseRGB, alpha: 0.14,
                                 over: Theme.cardRGB),
                       "expenseLight on expense 0.14 tint/card")
        assertContrast(Theme.expenseLightRGB, on: Theme.cardRGB,
                       "expenseLight on card")
        assertContrast(Theme.expenseLightRGB, on: Theme.cardLightRGB,
                       "expenseLight on cardLight")
    }

    /// 「查看全部」：accentLight 字 on accent 0.15 tint / cardLight
    /// （accent 本身得 4.33:1）。
    func testAccentLightOnViewAllTint() {
        assertContrast(Theme.accentLightRGB,
                       on: blend(Theme.accentRGB, alpha: 0.15,
                                 over: Theme.cardLightRGB),
                       "accentLight on accent 0.15 tint/cardLight")
    }

    /// 頒獎台：深字 on 獎牌色漸變底端（0.8 opacity / card）。
    /// 改前 0.55：銅得 3.14:1。
    func testPodiumLabelOnMedalGradientBottom() {
        let medals: [(String, Theme.RGB)] = [
            ("gold", (0.98, 0.78, 0.25)),
            ("silver", (0.78, 0.82, 0.88)),
            ("bronze", (0.85, 0.55, 0.35))
        ]
        for (name, rgb) in medals {
            assertContrast(Theme.backgroundRGB,
                           on: blend(rgb, alpha: 0.8, over: Theme.cardRGB),
                           "podium 深字 on \(name) 0.8/card")
        }
    }

    /// Widget「＋記帳」白字底改 accentFill 深藍；muted 奶油
    /// 0.72 on 漸變最光兩端（boxFill 白 0.065 疊底）。
    /// 改前：白字 on #0099FF 得 3.00:1，muted 0.62 藍端 3.93:1。
    func testWidgetAddButtonAndMutedContrast() {
        let white: Theme.RGB = (1, 1, 1)
        assertContrast(white, on: Theme.accentFillRGB,
                       "widget 白字 on accentFill")
        let cream = Theme.textRGB
        let gradientEnds: [(String, Theme.RGB)] = [
            ("brownMid", (51.0 / 255.0, 37.0 / 255.0, 31.0 / 255.0)),
            ("blueEnd", (34.0 / 255.0, 63.0 / 255.0, 87.0 / 255.0))
        ]
        for (name, end) in gradientEnds {
            let box = blend(white, alpha: 0.065, over: end)
            assertContrast(blend(cream, alpha: 0.72, over: box),
                           on: box, "widget muted 0.72 on box/\(name)")
        }
    }

    /// Watch 快速記帳：accentLight 字 on blue 0.16 tint 疊
    /// 漸變藍端（改前 blue 字得 2.96:1）。
    func testWatchQuickAddContrast() {
        let blueEnd: Theme.RGB = (34.0 / 255.0, 63.0 / 255.0, 87.0 / 255.0)
        assertContrast(Theme.accentLightRGB,
                       on: blend(Theme.accentRGB, alpha: 0.16, over: blueEnd),
                       "watch accentLight on blue 0.16 tint/blueEnd")
    }

    /// 五尺寸算術守衛（家規 #12）：375／390–402／430–440／
    /// Duo 外 466／Duo 內 669。呢度只守「固定闊度總和唔爆」
    /// 嘅版面，唔代替模擬器／實機截圖。
    func testFiveSizeFixedWidthBudgets() {
        let widths: [CGFloat] = [375, 390, 402, 430, 440, 466, 669]
        for width in widths {
            // 頁首：搜尋＋見圖＋篩選三個 44pt 掣＋間距 8×3＋邊距 32，
            // wordmark 至少留 100pt 唔俾擠走。
            let headerFixed: CGFloat = 44 * 3 + 8 * 3 + 32
            XCTAssertGreaterThanOrEqual(width - headerFixed, 100,
                                        "\(width)pt 頁首 wordmark 空間唔夠")
            // 子分頁一般字級：5 格平均分（邊距 32）。
            XCTAssertGreaterThanOrEqual((width - 32) / 5, 60,
                                        "\(width)pt 子分頁每格太窄")
            // 分類格一般字級 4 欄：邊距 40＋欄距 36。
            XCTAssertGreaterThanOrEqual((width - 40 - 36) / 4, 70,
                                        "\(width)pt 分類格每格太窄")
            // 日曆 7 欄：邊距 32＋欄距 36，格闊要夠 44pt 撳位高
            // 之外，闊度至少容納兩位日數。
            XCTAssertGreaterThanOrEqual((width - 32 - 36) / 7, 40,
                                        "\(width)pt 日曆格太窄")
        }
        // AX 子分頁橫捲每格 96pt，5 格總闊可以超出畫面（捲動），
        // 但單格唔可以闊過最窄畫面可用闊，唔係永遠睇唔晒一格。
        XCTAssertLessThanOrEqual(96, 375 - 32)
        // AX 分類格 2 欄喺 375pt 每格闊度。
        XCTAssertGreaterThanOrEqual((375 - 40 - 12) / 2, 140)
    }
}
