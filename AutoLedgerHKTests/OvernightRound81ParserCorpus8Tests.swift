import XCTest
@testable import AutoLedgerHK

/// Overnight round81 parser corpus8（本地，未 push）：分期貸款
/// BNPL／積分里數回贈兌換／家庭照顧／牌照罰款法律共 180 條
/// 合成訊息喺 Linux 用真 parser compile 跑過（harness 見
/// hidden_files/r81-harness）。修咗：開戶獎賞高達夾存入維持
/// 條件、院舍月費將調整下月生效當交易入帳，積分兌換年費
/// 實付零元拎兌換價值當支出，按揭放款存入賣方律師戶口當
/// 收入，信用卡還款成功夾積分到期俾守衛吞走，回贈被撤回
/// 已從戶口扣除當推廣忽略；逾期還款利息／按揭部分提前還款
/// 當信用卡轉賬、積分兌換禮品運費當轉賬、陪月尾款／遺產
/// 承辦費用／和解賠償轉賬俾外人當自己轉賬、超市積分兌換
/// 現金回贈當支出、簽賬獎賞存入信用卡戶口當轉賬、積分
/// 兌換禮券已發放當轉賬、現金券／里數稅費／積分訂單退款
/// 已退回自己戶口當轉賬甚至支出。現金透支跟既有設計當
/// 轉賬＋待確認；按揭放款跟 round23 設計唔入帳。
final class OvernightRound81ParserCorpus8Tests: XCTestCase {

    private func assertCase(_ message: String, _ direction: TransactionDirection,
                            _ currency: String, _ amountMinor: Int,
                            file: StaticString = #filePath,
                            line: UInt = #line) {
        switch BankMessageParser.parse(message) {
        case .transaction(let txn):
            XCTAssertEqual(txn.direction, direction, message, file: file, line: line)
            XCTAssertEqual(txn.currencyCode, currency, message, file: file, line: line)
            XCTAssertEqual(txn.amountMinor, amountMinor, message, file: file, line: line)
        case .ignored(let reason):
            XCTFail("唔應該忽略「\(message)」：\(reason)", file: file, line: line)
        }
    }

    private func assertIgnored(_ message: String,
                               file: StaticString = #filePath,
                               line: UInt = #line) {
        if case .transaction(let txn) = BankMessageParser.parse(message) {
            XCTFail("應該忽略「\(message)」，實際入帳 "
                    + "\(txn.currencyCode) \(txn.amountMinor) \(txn.direction)",
                    file: file, line: line)
        }
    }


    func testInstalmentLoan() {
        assertCase("Atome 先買後付第一期 HKD 450.00 已扣賬，訂單編號 A881", .expense, "HKD", 45000) // LN01
        assertCase("PayLater 分期供款 HKD 612.50 已自動扣除", .expense, "HKD", 61250) // LN02
        assertCase("信用卡分期每月供款 HKD 1,250.00 已扣賬，期數 3/12", .expense, "HKD", 125000) // LN03
        assertCase("商戶免息分期首期 HKD 833.33 已扣除，購買手提電腦", .expense, "HKD", 83333) // LN04
        assertCase("私人貸款每月還款 HKD 4,180.00 已從戶口扣除", .expense, "HKD", 418000) // LN05
        assertCase("按揭供款 HKD 21,340.55 已於今日扣除，貸款戶口尾號 7788", .expense, "HKD", 2134055) // LN06
        assertCase("信用卡還款 HKD 9,876.54 已成功，款項已入信用卡戶口", .transfer, "HKD", 987654) // LN07
        assertCase("結單全數還款 HKD 12,300.00 已扣除，信用卡尾號 4321", .transfer, "HKD", 1230000) // LN08
        assertCase("最低還款額 HKD 300.00 已繳付成功，信用卡尾號 9876", .transfer, "HKD", 30000) // LN09
        assertCase("現金透支 HKD 5,000.00 已存入你的戶口，手續費另計", .transfer, "HKD", 500000) // LN10
        assertCase("現金透支手續費 HKD 150.00 已扣除", .expense, "HKD", 15000) // LN11
        assertCase("逾期還款利息 HKD 86.40 已扣除，信用卡尾號 4321", .expense, "HKD", 8640) // LN12
        assertCase("貸款逾期罰息 HKD 210.00 已從戶口扣除", .expense, "HKD", 21000) // LN13
        assertCase("提前還款手續費 HKD 800.00 已扣除，私人貸款戶口", .expense, "HKD", 80000) // LN14
        assertCase("貸款提前清還 HKD 48,000.00 已成功扣除，貸款已結清", .expense, "HKD", 4800000) // LN15
        assertCase("按揭部分提前還款 HKD 100,000.00 已扣除", .expense, "HKD", 10000000) // LN16
        assertCase("結餘轉戶手續費 HKD 600.00 已扣除", .expense, "HKD", 60000) // LN17
        assertCase("信用卡年費 HKD 1,800.00 已扣除，尾號 4321", .expense, "HKD", 180000) // LN18
        assertCase("信用卡年費豁免回贈 HKD 1,800.00 已存入信用卡戶口", .income, "HKD", 180000) // LN19
        assertCase("分期付款取消手續費 HKD 250.00 已扣除", .expense, "HKD", 25000) // LN20
        assertCase("BNPL 逾期費用 HKD 95.00 已自動扣賬", .expense, "HKD", 9500) // LN21
        assertCase("先買後付尾期 HKD 450.00 已扣賬，計劃已完成", .expense, "HKD", 45000) // LN22
        assertCase("車貸每月供款 HKD 5,960.00 已自動轉賬扣除", .expense, "HKD", 596000) // LN23
        assertCase("裝修貸款還款 HKD 3,750.00 已扣賬", .expense, "HKD", 375000) // LN24
        assertCase("稅務貸款每月還款 HKD 2,890.00 已扣除", .expense, "HKD", 289000) // LN25
        assertCase("學生貸款還款 HKD 1,120.00 已自動扣除", .expense, "HKD", 112000) // LN26
        assertCase("貸款款項 HKD 80,000.00 已存入你的戶口", .income, "HKD", 8000000) // LN27
        assertIgnored("按揭貸款 HKD 3,800,000.00 已存入賣方律師戶口") // LN28
        assertCase("信用卡退款 HKD 1,299.00 已退回信用卡戶口，商戶取消訂單", .income, "HKD", 129900) // LN29
        assertCase("分期購物退款 HKD 416.67 已退回你的戶口", .income, "HKD", 41667) // LN30
        assertCase("Your instalment of HKD 750.00 has been debited from your account", .expense, "HKD", 75000) // LN31
        assertCase("Credit card repayment of HKD 6,540.00 was successful", .transfer, "HKD", 654000) // LN32
        assertCase("Loan repayment HKD 3,200.00 debited successfully", .expense, "HKD", 320000) // LN33
        assertCase("分期付款：每期 HKD 500.00，共 6 期，第二期已扣除", .expense, "HKD", 50000) // LN34
        assertCase("信用卡自動轉賬還款 HKD 7,210.00 已成功扣除", .transfer, "HKD", 721000) // LN35
        assertCase("貸款利息 HKD 1,430.00 已扣除，本金另行還款", .expense, "HKD", 143000) // LN36
    }

    func testPointsMilesCashback() {
        assertCase("信用卡現金回贈 HKD 268.00 已存入你的戶口", .income, "HKD", 26800) // PT01
        assertCase("簽賬回贈 HKD 120.50 已入賬至信用卡戶口", .income, "HKD", 12050) // PT02
        assertCase("里數兌換機票，稅費 HKD 1,120.00 已扣除", .expense, "HKD", 112000) // PT03
        assertCase("積分兌換禮品，運費 HKD 45.00 已付款成功", .expense, "HKD", 4500) // PT04
        assertCase("積分加現金購物，實付現金 HKD 199.00 已扣賬", .expense, "HKD", 19900) // PT05
        assertCase("會員積分兌換 HKD 80.00 已扣減賬單，實付 HKD 320.00 已付款", .expense, "HKD", 32000) // PT06
        assertCase("油站積分兌換現金券 HKD 100.00 已存入你的賬戶", .income, "HKD", 10000) // PT07
        assertCase("超市積分兌換現金回贈 HKD 50.00 已入賬", .income, "HKD", 5000) // PT08
        assertCase("航空里數購買 HKD 2,400.00 已付款成功，共 20,000 里", .expense, "HKD", 240000) // PT09
        assertCase("里數延期費用 HKD 350.00 已扣除", .expense, "HKD", 35000) // PT10
        assertCase("積分轉贈手續費 HKD 60.00 已扣除", .expense, "HKD", 6000) // PT11
        assertCase("收到朋友轉贈積分兌換現金 HKD 90.00 已存入戶口", .income, "HKD", 9000) // PT12
        assertCase("電子錢包回贈 HKD 25.00 已存入錢包餘額", .income, "HKD", 2500) // PT13
        assertCase("PayMe 回贈 HKD 18.00 已入賬", .income, "HKD", 1800) // PT14
        assertCase("八達通交通補貼回贈 HKD 133.50 已存入八達通", .income, "HKD", 13350) // PT15
        assertCase("商場積分兌換泊車，實付 HKD 20.00 已扣賬", .expense, "HKD", 2000) // PT16
        assertCase("酒店積分兌換住宿，稅費 HKD 210.00 已扣除", .expense, "HKD", 21000) // PT17
        assertCase("Cashback of HKD 315.00 has been credited to your account", .income, "HKD", 31500) // PT18
        assertCase("Rebate HKD 88.00 credited to your credit card account", .income, "HKD", 8800) // PT19
        assertCase("Points redemption: cash portion HKD 150.00 debited successfully", .expense, "HKD", 15000) // PT20
        assertIgnored("信用卡積分兌換年費 HKD 900.00 已扣減賬單，實付 HKD 0.00") // PT21
        assertCase("里數兌換升級，附加費 HKD 680.00 已付款成功", .expense, "HKD", 68000) // PT22
        assertCase("會員生日回贈 HKD 100.00 已存入你的戶口", .income, "HKD", 10000) // PT23
        assertCase("推薦朋友獎賞 HKD 200.00 已入賬", .income, "HKD", 20000) // PT24
        assertCase("開戶獎賞現金 HKD 500.00 已存入戶口", .income, "HKD", 50000) // PT25
        assertCase("簽賬獎賞 HKD 1,000.00 已存入信用卡戶口", .income, "HKD", 100000) // PT26
        assertCase("積分兌換超市禮券 HKD 200.00 已發放到你的賬戶", .income, "HKD", 20000) // PT27
        assertCase("電子禮券消費 HKD 150.00 已扣減，實付現金 HKD 35.00 已付款", .expense, "HKD", 3500) // PT28
        assertCase("現金券消費後退款 HKD 60.00 已退回你的戶口", .income, "HKD", 6000) // PT29
        assertCase("里數兌換機票取消，稅費退款 HKD 890.00 已退回信用卡", .income, "HKD", 89000) // PT30
        assertCase("積分兌換訂單取消，實付現金退款 HKD 199.00 已退回戶口", .income, "HKD", 19900) // PT31
        assertCase("回贈被撤回 HKD 120.00 已從戶口扣除", .expense, "HKD", 12000) // PT32
        assertCase("積分兌換手續費 HKD 30.00 已扣除", .expense, "HKD", 3000) // PT33
        assertCase("外幣簽賬回贈 HKD 145.60 已入賬", .income, "HKD", 14560) // PT34
        assertCase("網購平台 coins 兌換，實付 HKD 76.00 已付款成功", .expense, "HKD", 7600) // PT35
        assertCase("會員積分購買 HKD 180.00 已扣賬，共 3,000 分", .expense, "HKD", 18000) // PT36
    }

    func testFamilyCare() {
        assertCase("外傭人工 HKD 5,100.00 已轉賬至姐姐戶口", .expense, "HKD", 510000) // FM01
        assertCase("外傭膳食津貼 HKD 1,236.00 已轉賬俾姐姐", .expense, "HKD", 123600) // FM02
        assertCase("外傭中介費 HKD 12,800.00 已付款成功", .expense, "HKD", 1280000) // FM03
        assertCase("外傭保險保費 HKD 1,680.00 已繳付", .expense, "HKD", 168000) // FM04
        assertCase("外傭機票 HKD 2,340.00 已付款成功，商戶：旅行社", .expense, "HKD", 234000) // FM05
        assertCase("外傭續約費用 HKD 460.00 已扣除", .expense, "HKD", 46000) // FM06
        assertCase("托兒服務月費 HKD 4,800.00 已自動轉賬扣除", .expense, "HKD", 480000) // FM07
        assertCase("保姆服務費 HKD 900.00 已轉賬俾陳姑娘", .expense, "HKD", 90000) // FM08
        assertCase("陪月服務訂金 HKD 8,000.00 已付款成功", .expense, "HKD", 800000) // FM09
        assertCase("陪月尾款 HKD 22,000.00 已轉賬至陪月員戶口", .expense, "HKD", 2200000) // FM10
        assertCase("安老院舍月費 HKD 16,500.00 已自動轉賬扣除", .expense, "HKD", 1650000) // FM11
        assertCase("長者日間護理中心月費 HKD 3,200.00 已繳付", .expense, "HKD", 320000) // FM12
        assertCase("上門護理服務費 HKD 1,450.00 已付款成功", .expense, "HKD", 145000) // FM13
        assertCase("物理治療上門服務 HKD 850.00 已扣賬，俾父親", .expense, "HKD", 85000) // FM14
        assertCase("家居清潔服務 HKD 600.00 已付款成功", .expense, "HKD", 60000) // FM15
        assertCase("鐘點家務助理 HKD 480.00 已轉賬俾李姐", .expense, "HKD", 48000) // FM16
        assertCase("嬰兒用品訂購 HKD 720.00 已扣賬，商戶：母嬰店", .expense, "HKD", 72000) // FM17
        assertCase("奶粉訂購 HKD 1,596.00 已付款成功", .expense, "HKD", 159600) // FM18
        assertCase("尿片訂購 HKD 438.00 已扣賬", .expense, "HKD", 43800) // FM19
        assertCase("長者醫療用品 HKD 980.00 已付款成功，商戶：藥房", .expense, "HKD", 98000) // FM20
        assertCase("輪椅租用月費 HKD 450.00 已扣除", .expense, "HKD", 45000) // FM21
        assertCase("助聽器 HKD 12,800.00 已付款成功，俾母親", .expense, "HKD", 1280000) // FM22
        assertCase("家庭醫生上門診金 HKD 1,200.00 已扣賬", .expense, "HKD", 120000) // FM23
        assertCase("子女興趣班月費 HKD 1,680.00 已自動扣除", .expense, "HKD", 168000) // FM24
        assertCase("校車月費 HKD 950.00 已繳付成功", .expense, "HKD", 95000) // FM25
        assertCase("學校午膳月費 HKD 780.00 已扣除", .expense, "HKD", 78000) // FM26
        assertCase("託管中心月費 HKD 2,600.00 已付款成功", .expense, "HKD", 260000) // FM27
        assertCase("夏令營費用 HKD 3,880.00 已扣賬", .expense, "HKD", 388000) // FM28
        assertCase("家庭保險保費 HKD 2,450.00 已自動轉賬扣除", .expense, "HKD", 245000) // FM29
        assertCase("家居維修師傅費 HKD 1,800.00 已轉賬俾師傅", .expense, "HKD", 180000) // FM30
        assertCase("通渠服務費 HKD 650.00 已付款成功", .expense, "HKD", 65000) // FM31
        assertCase("冷氣清洗服務 HKD 880.00 已扣賬", .expense, "HKD", 88000) // FM32
        assertCase("搬屋服務費 HKD 3,600.00 已付款成功", .expense, "HKD", 360000) // FM33
        assertCase("迷你倉月費 HKD 720.00 已自動扣除", .expense, "HKD", 72000) // FM34
        assertCase("寵物寄養費 HKD 1,260.00 已付款成功", .expense, "HKD", 126000) // FM35
        assertCase("寵物美容 HKD 520.00 已扣賬，商戶：寵物店", .expense, "HKD", 52000) // FM36
    }

    func testLicenceFineLegal() {
        assertCase("駕駛執照續期費用 HKD 900.00 已繳付成功", .expense, "HKD", 90000) // GV01
        assertCase("車輛牌照續期 HKD 5,794.00 已扣除", .expense, "HKD", 579400) // GV02
        assertCase("護照申請費用 HKD 370.00 已付款成功", .expense, "HKD", 37000) // GV03
        assertCase("身份證換領費用 HKD 370.00 已繳付", .expense, "HKD", 37000) // GV04
        assertCase("定額罰款 HKD 320.00 已繳付成功，違例泊車", .expense, "HKD", 32000) // GV05
        assertCase("超速罰款 HKD 450.00 已扣除", .expense, "HKD", 45000) // GV06
        assertCase("圖書館逾期罰款 HKD 36.00 已付款成功", .expense, "HKD", 3600) // GV07
        assertCase("法庭罰款 HKD 2,000.00 已繳付成功", .expense, "HKD", 200000) // GV08
        assertCase("律師諮詢費 HKD 3,500.00 已付款成功", .expense, "HKD", 350000) // GV09
        assertCase("遺囑訂立律師費 HKD 6,800.00 已扣賬", .expense, "HKD", 680000) // GV10
        assertCase("遺產承辦費用 HKD 12,000.00 已轉賬至律師行戶口", .expense, "HKD", 1200000) // GV11
        assertCase("離婚律師費 HKD 25,000.00 已付款成功", .expense, "HKD", 2500000) // GV12
        assertCase("小額錢債審裁處申請費 HKD 120.00 已繳付", .expense, "HKD", 12000) // GV13
        assertCase("公證費用 HKD 1,500.00 已付款成功", .expense, "HKD", 150000) // GV14
        assertCase("商業登記續期費用 HKD 2,150.00 已扣除", .expense, "HKD", 215000) // GV15
        assertCase("公司註冊費用 HKD 1,720.00 已繳付成功", .expense, "HKD", 172000) // GV16
        assertCase("商標註冊申請費 HKD 2,000.00 已扣賬", .expense, "HKD", 200000) // GV17
        assertCase("專利申請費用 HKD 5,600.00 已付款成功", .expense, "HKD", 560000) // GV18
        assertCase("牌照年費 HKD 3,300.00 已自動轉賬扣除", .expense, "HKD", 330000) // GV19
        assertCase("食肆牌照續期費用 HKD 4,200.00 已繳付", .expense, "HKD", 420000) // GV20
        assertCase("地產代理牌照續期 HKD 1,280.00 已扣除", .expense, "HKD", 128000) // GV21
        assertCase("保險代理牌照年費 HKD 980.00 已繳付成功", .expense, "HKD", 98000) // GV22
        assertCase("強積金中介人註冊費 HKD 850.00 已扣賬", .expense, "HKD", 85000) // GV23
        assertCase("法庭訟費 HKD 18,000.00 已轉賬至律師行", .expense, "HKD", 1800000) // GV24
        assertCase("和解賠償 HKD 30,000.00 已轉賬至對方戶口", .expense, "HKD", 3000000) // GV25
        assertCase("收到和解賠償 HKD 30,000.00 已存入你的戶口", .income, "HKD", 3000000) // GV26
        assertCase("法庭判令賠償 HKD 15,000.00 已存入你的戶口", .income, "HKD", 1500000) // GV27
        assertCase("保證金 HKD 10,000.00 已繳付至法庭", .expense, "HKD", 1000000) // GV28
        assertCase("保證金退回 HKD 10,000.00 已存入你的戶口", .income, "HKD", 1000000) // GV29
        assertCase("法律援助分擔費用 HKD 4,500.00 已繳付", .expense, "HKD", 450000) // GV30
        assertCase("調解服務費 HKD 2,800.00 已付款成功", .expense, "HKD", 280000) // GV31
        assertCase("仲裁費用 HKD 9,600.00 已扣賬", .expense, "HKD", 960000) // GV32
        assertCase("土地註冊查冊費用 HKD 100.00 已付款成功", .expense, "HKD", 10000) // GV33
        assertCase("公司查冊費用 HKD 22.00 已扣除", .expense, "HKD", 2200) // GV34
        assertCase("出生證明書副本費用 HKD 140.00 已繳付", .expense, "HKD", 14000) // GV35
        assertCase("結婚證書副本費用 HKD 140.00 已付款成功", .expense, "HKD", 14000) // GV36
    }

    func testNoticesAndControls() {
        assertIgnored("信用卡結單已發出，應繳金額 HKD 8,432.10，到期日 2026-12-28") // NT01
        assertIgnored("最低還款額 HKD 250.00，請於到期日前還款") // NT02
        assertIgnored("你的分期計劃已批核，每月供款 HKD 999.00，首期下月扣除") // NT03
        assertIgnored("私人貸款預先批核高達 HKD 300,000.00，立即申請") // NT04
        assertIgnored("貸款申請已批核，貸款額 HKD 100,000.00，確認後存入") // NT05
        assertIgnored("按揭貸款申請已批核，貸款額 HKD 4,500,000.00") // NT06
        assertIgnored("信用卡額度已提升至 HKD 120,000.00") // NT07
        assertIgnored("可用信用額 HKD 45,600.00，結單結餘 HKD 8,432.10") // NT08
        assertIgnored("分期購物優惠：每月只需 HKD 416.67，共 12 期，立即選購") // NT09
        assertIgnored("先買後付額度已批核 HKD 20,000.00，購物時可選分期") // NT10
        assertIgnored("貸款每月還款 HKD 3,200.00 將於下月 1 日自動扣賬，請確保結餘充足") // NT11
        assertIgnored("按揭供款 HKD 18,500.00 將於下月扣除") // NT12
        assertIgnored("信用卡積分 12,500 分將於月底到期，價值高達 HKD 125.00") // NT13
        assertIgnored("里數結餘 45,000 里，將於年底到期，快啲兌換") // NT14
        assertIgnored("會員積分結餘 8,800 分，相當於 HKD 88.00") // NT15
        assertIgnored("簽賬回贈高達 HKD 500.00，登記後消費滿 HKD 5,000.00 可獲") // NT16
        assertIgnored("開戶獎賞高達 HKD 1,000.00，存入 HKD 100,000.00 並維持 3 個月") // NT17
        assertIgnored("外傭合約將於下月到期，續約費用 HKD 460.00，請安排續約") // NT18
        assertIgnored("安老院舍月費將調整至 HKD 17,200.00，下月生效") // NT19
        assertIgnored("托兒服務招生，月費 HKD 4,800.00，歡迎報名") // NT20
        assertIgnored("駕駛執照將於下月到期，續期費用 HKD 900.00，請及時續期") // NT21
        assertIgnored("車輛牌照即將到期，續期費用 HKD 5,794.00") // NT22
        assertIgnored("定額罰款通知書：違例泊車罰款 HKD 320.00，請於 21 日內繳付") // NT23
        assertIgnored("法庭聆訊通知：案件將於下月審理，索償金額 HKD 50,000.00") // NT24
        assertIgnored("律師行報價：遺囑訂立費用 HKD 6,800.00，歡迎查詢") // NT25
        assertIgnored("商業登記將於下月到期，續期費用 HKD 2,150.00") // NT26
        assertIgnored("信用卡還款 HKD 8,000.00 失敗，戶口結餘不足") // NT27
        assertIgnored("分期供款扣賬失敗 HKD 999.00，請確保結餘充足") // NT28
        assertCase("貸款還款 HKD 3,200.00 已扣除，下期還款將於下月自動扣賬", .expense, "HKD", 320000) // NT29
        assertCase("信用卡還款 HKD 8,000.00 已成功，積分將於年底到期", .transfer, "HKD", 800000) // NT30
        assertCase("現金回贈 HKD 268.00 已存入戶口，積分結餘 12,500 分將到期", .income, "HKD", 26800) // NT31
        assertCase("外傭人工 HKD 5,100.00 已轉賬，下月合約將到期請安排續約", .expense, "HKD", 510000) // NT32
        assertCase("定額罰款 HKD 320.00 已繳付成功，逾期將加收附加費", .expense, "HKD", 32000) // NT33
        assertCase("駕駛執照續期 HKD 900.00 已繳付，下次續期為 10 年後", .expense, "HKD", 90000) // NT34
        assertCase("分期首期 HKD 500.00 已扣除，餘下 5 期將每月自動扣賬", .expense, "HKD", 50000) // NT35
        assertCase("里數兌換稅費 HKD 890.00 已扣除，里數結餘將於年底到期", .expense, "HKD", 89000) // NT36
    }
}
