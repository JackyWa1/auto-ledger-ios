import XCTest
@testable import AutoLedgerHK

/// Parser round5：轉數快 x 銀聯二維碼支付
/// （2026-12-14 推出，首批九間機構、每筆
/// HK$8,000／每日 HK$10,000 上限，掃銀聯商戶
/// 二維碼經轉數快由銀行戶口扣賬）、銀聯／
/// Mastercard／JCB 卡組織戶口推斷。
/// 服務公告同上限金額唔係交易，要忽略；真付款／
/// 退款照入，唔俾公告守衛吞。每類都有 completed
/// control。
final class ParserRound5FPSUnionPayTests: XCTestCase {

private var savedCustomCategories: [CustomCategory] = []
private var savedDisplayCurrency: String?

override func setUp() {
super.setUp()
savedCustomCategories = FeatureStore.customCategories
FeatureStore.customCategories = []
savedDisplayCurrency = UserDefaults.standard.string(forKey: "displayCurrency")
FeatureStore.displayCurrency = "HKD"
}

override func tearDown() {
FeatureStore.customCategories = savedCustomCategories
if let savedDisplayCurrency {
UserDefaults.standard.set(savedDisplayCurrency, forKey: "displayCurrency")
} else {
UserDefaults.standard.removeObject(forKey: "displayCurrency")
}
super.tearDown()
}

// MARK: - helpers

private func assertIgnored(_ messages: [String],
file: StaticString = #filePath,
line: UInt = #line) {
for message in messages {
let detailed = BankMessageParser.parseDetailed(message)
guard case.ignored = detailed.result else {
XCTFail("預期被忽略但入咗帳：\(message)",
file: file, line: line)
continue
}
// Hard ignore：捷徑金額欄位 fallback 都唔可以救返入帳。
XCTAssertEqual(detailed.ignoreKind?.blocksAmountFallback, true,
message, file: file, line: line)
}
}

private func assertParsed(
_ message: String, amountMinor: Int,
direction: TransactionDirection,
merchant: String? = nil,
category: ExpenseCategory? = nil,
currencyCode: String? = nil,
hkdMinor: Int? = nil,
file: StaticString = #filePath, line: UInt = #line
) {
switch BankMessageParser.parse(message) {
case.ignored(let reason):
XCTFail("預期成功解析但被忽略（\(reason)）：\(message)",
file: file, line: line)
case.transaction(let parsed):
XCTAssertEqual(parsed.amountMinor, amountMinor, message,
file: file, line: line)
XCTAssertEqual(parsed.direction, direction, message,
file: file, line: line)
if let merchant {
XCTAssertEqual(parsed.merchant, merchant, message,
file: file, line: line)
}
if let category {
XCTAssertEqual(parsed.category, category, message,
file: file, line: line)
}
if let currencyCode {
XCTAssertEqual(parsed.currencyCode, currencyCode, message,
file: file, line: line)
}
if let hkdMinor {
XCTAssertEqual(parsed.hkdMinor, hkdMinor, message,
file: file, line: line)
}
}
}

private func assertInfer(_ sender: String?, _ message: String,
_ expected: String,
file: StaticString = #filePath,
line: UInt = #line) {
XCTAssertEqual(
BankMessageParser.inferAccountName(
sender: sender, message: message),
expected, message, file: file, line: line)
}

// MARK: - FPS x 銀聯二維碼商戶付款：支出，戶口係銀行

func testFPSUnionPayQRMerchantPaymentExpense() {
assertParsed(
"轉數快x銀聯二維碼支付成功 HKD 128.00，商戶：金華茶餐廳",
amountMinor: 12800, direction:.expense,
merchant: "金華茶餐廳", category:.dining)
assertParsed(
"轉數快 x 銀聯二維碼付款 HKD 256.50，收款人：惠康超級市場，結餘 HKD 12,000.00",
amountMinor: 25650, direction:.expense,
merchant: "惠康超級市場", category:.supermarket)
assertParsed(
"FPS x UnionPay QR payment of HKD 88.00 at Starbucks, account debited",
amountMinor: 8800, direction:.expense,
merchant: "Starbucks")
// 簡體寫法（转数快／银联／二维码／商户）一樣認到。
assertParsed(
"转数快x银联二维码支付成功 CNY 88.00，商户：深圳便利店",
amountMinor: 8800, direction:.expense,
merchant: "深圳便利店", category:.convenience,
currencyCode: "CNY")
// 跨境付款寫明折合港幣：原額 CNY、hkdMinor 記實際港幣。
assertParsed(
"轉數快x銀聯二維碼付款成功 CNY 88.00，折合 HKD 96.50，商戶：深圳便利店",
amountMinor: 8800, direction:.expense,
merchant: "深圳便利店", currencyCode: "CNY",
hkdMinor: 9650)
// 明細順帶提每日上限：揀交易金額，唔揀上限金額。
assertParsed(
"轉數快x銀聯二維碼付款成功 HKD 128.00，商戶：金華茶餐廳，每日上限 HK$10,000",
amountMinor: 12800, direction:.expense,
merchant: "金華茶餐廳")
}

func testFPSUnionPayQRAccountIsBankNotCreditCard() {
// 經轉數快由銀行戶口扣賬，唔係碌銀聯信用卡；
// Mox 係首批參與機構，唔俾 mox→信用卡搶走。
assertInfer("Mox",
"轉數快x銀聯二維碼支付 HKD 60.00，商戶：7-Eleven",
"銀行")
assertInfer("BOCHK",
"FPS x UnionPay QR payment HKD 88.00 at Starbucks",
"銀行")
assertInfer(nil,
"转数快x银联二维码支付成功 CNY 88.00，商户：深圳便利店",
"銀行")
// 首批參與機構入面之前未認嘅銀行唔好跌做現金。
assertInfer("交銀", "付款成功 HKD 100.00，商戶：惠康", "銀行")
assertInfer("招商永隆", "付款成功 HKD 100.00，商戶：惠康", "銀行")
assertInfer("大眾銀行", "付款成功 HKD 100.00，商戶：惠康", "銀行")
assertInfer("浦發", "付款成功 HKD 100.00，商戶：惠康", "銀行")
assertInfer("Ele Bank", "付款成功 HKD 100.00，商戶：惠康", "銀行")
}

func testFPSUnionPayQRRefundIsIncome() {
assertParsed(
"轉數快x銀聯二維碼退款 HKD 128.00 已退回戶口，商戶：金華茶餐廳",
amountMinor: 12800, direction:.income,
merchant: "金華茶餐廳")
XCTAssertFalse(BankMessageParser.looksLikeIncome(
"轉數快x銀聯二維碼付款成功 HKD 128.00，收款人：金華茶餐廳"))
XCTAssertTrue(BankMessageParser.looksLikeIncome(
"轉數快x銀聯二維碼退款 HKD 128.00 已退回戶口"))
}

// MARK: - 服務公告／上限／失敗：忽略，真付款照入

func testFPSUnionPayServiceAnnouncementIgnored() {
assertIgnored([
"轉數快x銀聯二維碼支付將於12月14日推出，每筆上限 HK$8,000，每日上限 HK$10,000，詳情請參閱本行網頁",
"「轉數快 x 銀聯二維碼支付」服務即將推出，掃銀聯商戶二維碼即可付款，每日限額 HK$10,000",
"FPS x UnionPay QR payment launches on 14 December, daily limit HK$10,000, per transaction limit HK$8,000",
"銀聯二維碼支付服務推出，覆蓋逾一億商戶，每日上限 HK$10,000",
])
// Completed control：真付款成功照入支出，
// 唔俾公告／上限守衛吞。
assertParsed(
"轉數快x銀聯二維碼支付成功 HKD 128.00，商戶：金華茶餐廳",
amountMinor: 12800, direction:.expense,
merchant: "金華茶餐廳")
}

func testFPSUnionPayFailedOrOverLimitIgnored() {
assertIgnored([
"轉數快x銀聯二維碼付款失敗 HKD 500.00，商戶：淘寶，原因：超出每日上限 HK$10,000",
"轉數快x銀聯二維碼交易被拒 HKD 9,500.00，商戶：崇光，超出每日上限",
"FPS x UnionPay QR payment declined HKD 500.00 at Taobao",
])
// Completed control：上限之內嘅真付款照入。
assertParsed(
"轉數快x銀聯二維碼付款成功 HKD 500.00，商戶：淘寶",
amountMinor: 50000, direction:.expense,
merchant: "淘寶")
}

func testFPSControlsUnchanged() {
// 轉數快轉帳俾人照舊係轉賬，唔俾商戶付款判斷搶。
assertParsed(
"轉數快轉帳 HKD 500.00，收款人：陳大文",
amountMinor: 50000, direction:.transfer)
// 原有轉數快商戶付款照舊係支出。
assertParsed(
"轉數快付款 HKD 52.00，收款人：金華茶餐廳",
amountMinor: 5200, direction:.expense,
merchant: "金華茶餐廳", category:.dining)
}

// MARK: - 銀聯／Mastercard／JCB 戶口推斷

func testCardNetworkAccountInference() {
assertInfer(nil, "閣下銀聯信用卡(尾1234)於百佳簽賬 HKD 342.50", "信用卡")
assertInfer("UnionPay", "付款成功 HKD 200.00，商戶：IKEA", "信用卡")
assertInfer(nil, "雲閃付付款成功 HKD 45.00，商戶：麥當勞", "信用卡")
assertInfer(nil, "云闪付付款成功 HKD 45.00，商户：麦当劳", "信用卡")
assertInfer(nil, "Mastercard簽賬 HKD 500.00，商戶：Apple Store", "信用卡")
assertInfer(nil, "萬事達卡於崇光簽賬 HKD 1,200.00", "信用卡")
assertInfer("Mastercard", "簽賬 HKD 500.00，商戶：Apple Store", "信用卡")
assertInfer(nil, "JCB信用卡簽賬 JPY 12,800，商戶：東京酒店", "信用卡")
assertInfer(nil, "JCB卡付款 HKD 300.00，商戶：誠品", "信用卡")
assertInfer("JCB", "付款成功 HKD 300.00，商戶：誠品", "信用卡")
assertInfer(nil, "Visa卡簽賬 HKD 400.00，商戶：豐澤", "信用卡")
// 裸 visa 係簽證費，唔當 Visa 卡。
assertInfer(nil, "visa fee HKD 230.00 已付款", "現金")
}

func testDebitCardAccountInferenceIsBank() {
// 提款卡／借記卡直接扣銀行戶口，唔俾卡組織名搶做信用卡。
assertInfer(nil, "銀聯提款卡於惠康付款 HKD 120.00，已扣賬", "銀行")
assertInfer(nil, "銀聯借記卡付款 HKD 120.00，商戶：惠康", "銀行")
assertInfer(nil,
"Mastercard debit card payment HKD 80.00 at Wellcome, debited from account",
"銀行")
}

func testCardNetworkSpendingParses() {
assertParsed(
"閣下銀聯信用卡(尾1234)於百佳簽賬 HKD 342.50",
amountMinor: 34250, direction:.expense,
merchant: "百佳", category:.supermarket)
assertParsed(
"雲閃付付款成功 HKD 45.00，商戶：麥當勞",
amountMinor: 4500, direction:.expense,
merchant: "麥當勞", category:.dining)
assertParsed(
"Mastercard簽賬 HKD 500.00，商戶：Apple Store",
amountMinor: 50000, direction:.expense,
merchant: "Apple Store")
assertParsed(
"JCB卡付款 HKD 300.00，商戶：誠品",
amountMinor: 30000, direction:.expense,
merchant: "誠品")
assertParsed(
"銀聯提款卡於惠康付款 HKD 120.00，已扣賬",
amountMinor: 12000, direction:.expense,
merchant: "惠康", category:.supermarket)
}

func testCardNetworkPromoIgnored() {
assertIgnored([
"Mastercard 優惠：簽賬滿 HKD 500 送 HKD 50，立即登記",
"JCB 迎新獎賞：首3個月簽賬回贈高達 HKD 800，立即申請",
"銀聯信用卡迎新優惠：簽賬回贈高達 HKD 1,000，立即申請，條款及細則適用",
])
// Completed control：真簽賬照入，唔俾推廣守衛吞。
assertParsed(
"Mastercard簽賬成功 HKD 500.00，商戶：Apple Store",
amountMinor: 50000, direction:.expense,
merchant: "Apple Store")
}
}
