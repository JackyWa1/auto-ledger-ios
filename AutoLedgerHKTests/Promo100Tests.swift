import XCTest
@testable import AutoLedgerHK

/// 100 條香港常見推廣訊息（10 個發送者 x 10 種格式，全部模擬）
/// 必須全部被忽略；真交易對照組必須照常入帳。
final class Promo100Tests: XCTestCase {
    func test100PromoMessagesAllIgnored() {
        let promos: [String] = [
            "[Mox] Keeta 消費滿 HKD100 賺 HKD10 現金回贈，立即登記參加優惠，用卡簽賬即享！受條款及細則約束。借定唔借？還得到先好借！",
            "Mox 推廣：Foodpanda 優惠低至 HKD120，立即選購，數量有限，售完即止。條款及細則適用。",
            "Mox：迎新獎賞高達 HKD140，立即申請信用卡，登記參加抽獎。受條款約束。借定唔借？還得到先好借！",
            "Mox 限時優惠：百佳 原價 HKD160，特價 HKD25，輸入優惠碼即減，立即選購！",
            "Mox：於 麥當勞 簽賬滿 HKD180 回贈 HKD30，須登記參加推廣，條款及細則約束。",
            "Mox 禮遇：HKTVmall 消費滿 HKD200 送 HKD35 優惠券，立即登記，數量有限，送完即止。",
            "Mox promotion offer: spend HKD220 at 萬寧 earn HKD40 cashback, register now to join. Terms apply.",
            "Mox：屈臣氏 抽獎活動，消費滿 HKD240 有機會贏 HKD45 獎賞，立即參加！條款適用。",
            "Mox 優惠期至12月31日：莎莎 全場折扣，買滿 HKD260 減 HKD50，親臨門市選購，數量有限。",
            "Mox：登記參加四維賺，豐澤 簽賬 HKD280 賺 HKD55 回贈，優惠受條款約束。借定唔借？還得到先好借！",
            "[HSBC] Foodpanda 消費滿 HKD150 賺 HKD10 現金回贈，立即登記參加優惠，用卡簽賬即享！受條款及細則約束。借定唔借？還得到先好借！",
            "HSBC 推廣：惠康 優惠低至 HKD170，立即選購，數量有限，售完即止。條款及細則適用。",
            "HSBC：迎新獎賞高達 HKD190，立即申請信用卡，登記參加抽獎。受條款約束。借定唔借？還得到先好借！",
            "HSBC 限時優惠：麥當勞 原價 HKD210，特價 HKD25，輸入優惠碼即減，立即選購！",
            "HSBC：於 HKTVmall 簽賬滿 HKD230 回贈 HKD30，須登記參加推廣，條款及細則約束。",
            "HSBC 禮遇：萬寧 消費滿 HKD250 送 HKD35 優惠券，立即登記，數量有限，送完即止。",
            "HSBC promotion offer: spend HKD270 at 屈臣氏 earn HKD40 cashback, register now to join. Terms apply.",
            "HSBC：莎莎 抽獎活動，消費滿 HKD290 有機會贏 HKD45 獎賞，立即參加！條款適用。",
            "HSBC 優惠期至12月31日：豐澤 全場折扣，買滿 HKD310 減 HKD50，親臨門市選購，數量有限。",
            "HSBC：登記參加四維賺，Keeta 簽賬 HKD330 賺 HKD55 回贈，優惠受條款約束。借定唔借？還得到先好借！",
            "[恒生銀行] 惠康 消費滿 HKD200 賺 HKD10 現金回贈，立即登記參加優惠，用卡簽賬即享！受條款及細則約束。借定唔借？還得到先好借！",
            "恒生銀行 推廣：百佳 優惠低至 HKD220，立即選購，數量有限，售完即止。條款及細則適用。",
            "恒生銀行：迎新獎賞高達 HKD240，立即申請信用卡，登記參加抽獎。受條款約束。借定唔借？還得到先好借！",
            "恒生銀行 限時優惠：HKTVmall 原價 HKD260，特價 HKD25，輸入優惠碼即減，立即選購！",
            "恒生銀行：於 萬寧 簽賬滿 HKD280 回贈 HKD30，須登記參加推廣，條款及細則約束。",
            "恒生銀行 禮遇：屈臣氏 消費滿 HKD300 送 HKD35 優惠券，立即登記，數量有限，送完即止。",
            "恒生銀行 promotion offer: spend HKD320 at 莎莎 earn HKD40 cashback, register now to join. Terms apply.",
            "恒生銀行：豐澤 抽獎活動，消費滿 HKD340 有機會贏 HKD45 獎賞，立即參加！條款適用。",
            "恒生銀行 優惠期至12月31日：Keeta 全場折扣，買滿 HKD360 減 HKD50，親臨門市選購，數量有限。",
            "恒生銀行：登記參加四維賺，Foodpanda 簽賬 HKD380 賺 HKD55 回贈，優惠受條款約束。借定唔借？還得到先好借！",
            "[中銀香港] 百佳 消費滿 HKD250 賺 HKD10 現金回贈，立即登記參加優惠，用卡簽賬即享！受條款及細則約束。借定唔借？還得到先好借！",
            "中銀香港 推廣：麥當勞 優惠低至 HKD270，立即選購，數量有限，售完即止。條款及細則適用。",
            "中銀香港：迎新獎賞高達 HKD290，立即申請信用卡，登記參加抽獎。受條款約束。借定唔借？還得到先好借！",
            "中銀香港 限時優惠：萬寧 原價 HKD310，特價 HKD25，輸入優惠碼即減，立即選購！",
            "中銀香港：於 屈臣氏 簽賬滿 HKD330 回贈 HKD30，須登記參加推廣，條款及細則約束。",
            "中銀香港 禮遇：莎莎 消費滿 HKD350 送 HKD35 優惠券，立即登記，數量有限，送完即止。",
            "中銀香港 promotion offer: spend HKD370 at 豐澤 earn HKD40 cashback, register now to join. Terms apply.",
            "中銀香港：Keeta 抽獎活動，消費滿 HKD390 有機會贏 HKD45 獎賞，立即參加！條款適用。",
            "中銀香港 優惠期至12月31日：Foodpanda 全場折扣，買滿 HKD410 減 HKD50，親臨門市選購，數量有限。",
            "中銀香港：登記參加四維賺，惠康 簽賬 HKD430 賺 HKD55 回贈，優惠受條款約束。借定唔借？還得到先好借！",
            "[渣打銀行] 麥當勞 消費滿 HKD300 賺 HKD10 現金回贈，立即登記參加優惠，用卡簽賬即享！受條款及細則約束。借定唔借？還得到先好借！",
            "渣打銀行 推廣：HKTVmall 優惠低至 HKD320，立即選購，數量有限，售完即止。條款及細則適用。",
            "渣打銀行：迎新獎賞高達 HKD340，立即申請信用卡，登記參加抽獎。受條款約束。借定唔借？還得到先好借！",
            "渣打銀行 限時優惠：屈臣氏 原價 HKD360，特價 HKD25，輸入優惠碼即減，立即選購！",
            "渣打銀行：於 莎莎 簽賬滿 HKD380 回贈 HKD30，須登記參加推廣，條款及細則約束。",
            "渣打銀行 禮遇：豐澤 消費滿 HKD400 送 HKD35 優惠券，立即登記，數量有限，送完即止。",
            "渣打銀行 promotion offer: spend HKD420 at Keeta earn HKD40 cashback, register now to join. Terms apply.",
            "渣打銀行：Foodpanda 抽獎活動，消費滿 HKD440 有機會贏 HKD45 獎賞，立即參加！條款適用。",
            "渣打銀行 優惠期至12月31日：惠康 全場折扣，買滿 HKD460 減 HKD50，親臨門市選購，數量有限。",
            "渣打銀行：登記參加四維賺，百佳 簽賬 HKD480 賺 HKD55 回贈，優惠受條款約束。借定唔借？還得到先好借！",
            "[DBS] HKTVmall 消費滿 HKD350 賺 HKD10 現金回贈，立即登記參加優惠，用卡簽賬即享！受條款及細則約束。借定唔借？還得到先好借！",
            "DBS 推廣：萬寧 優惠低至 HKD370，立即選購，數量有限，售完即止。條款及細則適用。",
            "DBS：迎新獎賞高達 HKD390，立即申請信用卡，登記參加抽獎。受條款約束。借定唔借？還得到先好借！",
            "DBS 限時優惠：莎莎 原價 HKD410，特價 HKD25，輸入優惠碼即減，立即選購！",
            "DBS：於 豐澤 簽賬滿 HKD430 回贈 HKD30，須登記參加推廣，條款及細則約束。",
            "DBS 禮遇：Keeta 消費滿 HKD450 送 HKD35 優惠券，立即登記，數量有限，送完即止。",
            "DBS promotion offer: spend HKD470 at Foodpanda earn HKD40 cashback, register now to join. Terms apply.",
            "DBS：惠康 抽獎活動，消費滿 HKD490 有機會贏 HKD45 獎賞，立即參加！條款適用。",
            "DBS 優惠期至12月31日：百佳 全場折扣，買滿 HKD510 減 HKD50，親臨門市選購，數量有限。",
            "DBS：登記參加四維賺，麥當勞 簽賬 HKD530 賺 HKD55 回贈，優惠受條款約束。借定唔借？還得到先好借！",
            "[AlipayHK] 萬寧 消費滿 HKD400 賺 HKD10 現金回贈，立即登記參加優惠，用卡簽賬即享！受條款及細則約束。借定唔借？還得到先好借！",
            "AlipayHK 推廣：屈臣氏 優惠低至 HKD420，立即選購，數量有限，售完即止。條款及細則適用。",
            "AlipayHK：迎新獎賞高達 HKD440，立即申請信用卡，登記參加抽獎。受條款約束。借定唔借？還得到先好借！",
            "AlipayHK 限時優惠：豐澤 原價 HKD460，特價 HKD25，輸入優惠碼即減，立即選購！",
            "AlipayHK：於 Keeta 簽賬滿 HKD480 回贈 HKD30，須登記參加推廣，條款及細則約束。",
            "AlipayHK 禮遇：Foodpanda 消費滿 HKD500 送 HKD35 優惠券，立即登記，數量有限，送完即止。",
            "AlipayHK promotion offer: spend HKD520 at 惠康 earn HKD40 cashback, register now to join. Terms apply.",
            "AlipayHK：百佳 抽獎活動，消費滿 HKD540 有機會贏 HKD45 獎賞，立即參加！條款適用。",
            "AlipayHK 優惠期至12月31日：麥當勞 全場折扣，買滿 HKD560 減 HKD50，親臨門市選購，數量有限。",
            "AlipayHK：登記參加四維賺，HKTVmall 簽賬 HKD580 賺 HKD55 回贈，優惠受條款約束。借定唔借？還得到先好借！",
            "[PayMe] 屈臣氏 消費滿 HKD450 賺 HKD10 現金回贈，立即登記參加優惠，用卡簽賬即享！受條款及細則約束。借定唔借？還得到先好借！",
            "PayMe 推廣：莎莎 優惠低至 HKD470，立即選購，數量有限，售完即止。條款及細則適用。",
            "PayMe：迎新獎賞高達 HKD490，立即申請信用卡，登記參加抽獎。受條款約束。借定唔借？還得到先好借！",
            "PayMe 限時優惠：Keeta 原價 HKD510，特價 HKD25，輸入優惠碼即減，立即選購！",
            "PayMe：於 Foodpanda 簽賬滿 HKD530 回贈 HKD30，須登記參加推廣，條款及細則約束。",
            "PayMe 禮遇：惠康 消費滿 HKD550 送 HKD35 優惠券，立即登記，數量有限，送完即止。",
            "PayMe promotion offer: spend HKD570 at 百佳 earn HKD40 cashback, register now to join. Terms apply.",
            "PayMe：麥當勞 抽獎活動，消費滿 HKD590 有機會贏 HKD45 獎賞，立即參加！條款適用。",
            "PayMe 優惠期至12月31日：HKTVmall 全場折扣，買滿 HKD610 減 HKD50，親臨門市選購，數量有限。",
            "PayMe：登記參加四維賺，萬寧 簽賬 HKD630 賺 HKD55 回贈，優惠受條款約束。借定唔借？還得到先好借！",
            "[WeChat Pay HK] 莎莎 消費滿 HKD500 賺 HKD10 現金回贈，立即登記參加優惠，用卡簽賬即享！受條款及細則約束。借定唔借？還得到先好借！",
            "WeChat Pay HK 推廣：豐澤 優惠低至 HKD520，立即選購，數量有限，售完即止。條款及細則適用。",
            "WeChat Pay HK：迎新獎賞高達 HKD540，立即申請信用卡，登記參加抽獎。受條款約束。借定唔借？還得到先好借！",
            "WeChat Pay HK 限時優惠：Foodpanda 原價 HKD560，特價 HKD25，輸入優惠碼即減，立即選購！",
            "WeChat Pay HK：於 惠康 簽賬滿 HKD580 回贈 HKD30，須登記參加推廣，條款及細則約束。",
            "WeChat Pay HK 禮遇：百佳 消費滿 HKD600 送 HKD35 優惠券，立即登記，數量有限，送完即止。",
            "WeChat Pay HK promotion offer: spend HKD620 at 麥當勞 earn HKD40 cashback, register now to join. Terms apply.",
            "WeChat Pay HK：HKTVmall 抽獎活動，消費滿 HKD640 有機會贏 HKD45 獎賞，立即參加！條款適用。",
            "WeChat Pay HK 優惠期至12月31日：萬寧 全場折扣，買滿 HKD660 減 HKD50，親臨門市選購，數量有限。",
            "WeChat Pay HK：登記參加四維賺，屈臣氏 簽賬 HKD680 賺 HKD55 回贈，優惠受條款約束。借定唔借？還得到先好借！",
            "[八達通] 豐澤 消費滿 HKD550 賺 HKD10 現金回贈，立即登記參加優惠，用卡簽賬即享！受條款及細則約束。借定唔借？還得到先好借！",
            "八達通 推廣：Keeta 優惠低至 HKD570，立即選購，數量有限，售完即止。條款及細則適用。",
            "八達通：迎新獎賞高達 HKD590，立即申請信用卡，登記參加抽獎。受條款約束。借定唔借？還得到先好借！",
            "八達通 限時優惠：惠康 原價 HKD610，特價 HKD25，輸入優惠碼即減，立即選購！",
            "八達通：於 百佳 簽賬滿 HKD630 回贈 HKD30，須登記參加推廣，條款及細則約束。",
            "八達通 禮遇：麥當勞 消費滿 HKD650 送 HKD35 優惠券，立即登記，數量有限，送完即止。",
            "八達通 promotion offer: spend HKD670 at HKTVmall earn HKD40 cashback, register now to join. Terms apply.",
            "八達通：萬寧 抽獎活動，消費滿 HKD690 有機會贏 HKD45 獎賞，立即參加！條款適用。",
            "八達通 優惠期至12月31日：屈臣氏 全場折扣，買滿 HKD710 減 HKD50，親臨門市選購，數量有限。",
            "八達通：登記參加四維賺，莎莎 簽賬 HKD730 賺 HKD55 回贈，優惠受條款約束。借定唔借？還得到先好借！",
        ]
        XCTAssertEqual(promos.count, 100)
        for (index, promo) in promos.enumerated() {
            guard case .ignored = BankMessageParser.parse(promo) else {
                XCTFail("第 \(index + 1) 條推廣訊息唔應該入帳：\(promo)")
                continue
            }
        }
    }

    func testRealTransactionControlsStillParse() {
        let controls: [(String, Int)] = [
            ("Keeta 付款成功 HKD 128.50，已享優惠，商戶：Keeta", 12850),
            ("你喺 Keeta 消費咗 HKD 96.00", 9600),
            ("閣下信用卡(尾1234)於 Keeta 簽賬 HKD 110.00，可享現金回贈", 11000),
            ("閣下於惠康付款成功 HKD 88.20，已享會員優惠，結餘 HKD 1,000.00", 8820),
            ("已扣賬 HKD 120.00（優惠價），商戶：百佳", 12000),
            ("交易成功 HKD 50.00，優惠碼已使用，商戶：7-Eleven", 5000),
            ("AlipayHK 付款成功 HKD 66.00，商戶：麥當勞，已用優惠券", 6600),
            ("PayMe 已付款 HKD 45.00 俾大快活", 4500),
            ("WeChat Pay HK 付款成功 HKD 32.50，商戶：星巴克", 3250),
            ("Mox\n你喺百佳消費咗 HKD 342.50", 34250),
            ("Your txn of HKD 88.00 at WELLCOME was approved. Enjoy our offer.", 8800),
            ("現金回贈 HKD 20.00 已入賬", 2000),
            ("退款 HKD 59.00 已入賬，商戶：HKTVmall", 5900),
            ("八達通扣賬 HKD 12.50，餘額 HKD 88.00", 1250),
            ("閣下信用卡(尾1234)於豐澤簽賬 HKD 1,299.00，結餘 HKD 8,000.00", 129900),
            ("Foodpanda 付款成功 HKD 154.00", 15400),
            ("Deliveroo 已扣款 HKD 132.00", 13200),
            ("HSBC 信用卡簽賬 HKD 230.00，商戶：萬寧", 23000),
            ("恒生信用卡已扣賬 HKD 75.50，商戶：屈臣氏", 7550),
            ("中銀信用卡交易成功 HKD 210.00，商戶：莎莎", 21000),
        ]
        for (message, amount) in controls {
            switch BankMessageParser.parse(message) {
            case .transaction(let tx):
                XCTAssertEqual(tx.amountMinor, amount, message)
            case .ignored(let reason):
                XCTFail("真交易唔應該被忽略：\(message)（\(reason)）")
            }
        }
    }
}
