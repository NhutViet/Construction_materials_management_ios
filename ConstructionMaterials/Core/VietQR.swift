import Foundation

struct VietQRBankInfo {
    let bankCode: String
    let bankName: String
    let accountNo: String
    let accountName: String
}

enum VietQR {
    static let defaultAccount = VietQRBankInfo(
        bankCode: "VCB",
        bankName: "Vietcombank",
        accountNo: "108879382193",
        accountName: "Hoàng Công Nhựt Việt"
    )

    private static let bankKeywords: [(keywords: [String], code: String)] = [
        (["vietcombank", "vcb"], "VCB"),
        (["vietinbank", "icb", "công thương"], "ICB"),
        (["bidv", "đầu tư và phát triển"], "BIDV"),
        (["agribank", "vba", "nông nghiệp"], "VBA"),
        (["techcombank", "tcb", "kỹ thương"], "TCB"),
        (["acb", "á châu"], "ACB"),
        (["vpbank", "vpb", "thịnh vượng"], "VPB"),
        (["tpbank", "tpb", "tiên phong"], "TPB"),
        (["sacombank", "stb", "sài gòn thương tín"], "STB"),
        (["hdbank", "hdb", "phát triển thành phố"], "HDB"),
        (["mbbank", "mb", "quân đội"], "MB"),
        (["ocb", "phương đông"], "OCB"),
        (["vib", "quốc tế"], "VIB"),
        (["scb", "sài gòn"], "SCB"),
        (["eximbank", "eib", "xuất nhập khẩu"], "EIB"),
        (["msb", "hàng hải"], "MSB"),
        (["shb", "sài gòn - hà nội"], "SHB"),
        (["ncb", "quốc dân"], "NCB"),
        (["vab", "việt á"], "VAB"),
        (["nab", "nam á"], "NAB"),
        (["pgb", "xăng dầu"], "PGB"),
        (["vietbank", "thương tín"], "VIETBANK"),
        (["bvb", "bảo việt"], "BVB"),
        (["seab", "đông nam á"], "SEAB"),
        (["lpbank", "lpb", "lộc phát"], "LPB"),
        (["klb", "kiên long"], "KLB"),
        (["cimb", "cimb việt nam"], "CIMB"),
        (["woori", "wvn"], "WVN"),
        (["kbank", "kasikornbank"], "KBank"),
        (["cake", "ubank", "vietcapitalbank", "vccb"], "VCCB"),
        (["saigonbank", "sgicb"], "SAIGONBANK"),
        (["bacabank", "bab"], "BAB"),
        (["pvcombank", "pvcb"], "PVCB"),
        (["shinhanbank", "shbvn"], "SHBVN"),
        (["abbank", "abb"], "ABB"),
        (["coopbank", "hợp tác xã"], "COOPBANK"),
    ]

    static func bankInfo(from profile: Profile?) -> VietQRBankInfo {
        guard let profile else { return defaultAccount }

        let accountNo = profile.bankNumber?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let bankName = profile.bankName?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        guard !accountNo.isEmpty, !bankName.isEmpty else {
            return defaultAccount
        }

        let normalized = bankName.lowercased()
        let matchedCode = bankKeywords.first { entry in
            entry.keywords.contains { normalized.contains($0) }
        }?.code

        let fullname = profile.fullname?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let accountName = fullname.isEmpty ? profile.displayName : fullname

        return VietQRBankInfo(
            bankCode: matchedCode ?? defaultAccount.bankCode,
            bankName: bankName,
            accountNo: accountNo,
            accountName: accountName
        )
    }

    static func qrImageURL(bankInfo: VietQRBankInfo, amount: Double, content: String) -> URL? {
        guard amount > 0 else { return nil }

        var components = URLComponents(
            string: "https://img.vietqr.io/image/\(bankInfo.bankCode)-\(bankInfo.accountNo)-compact.jpg"
        )
        components?.queryItems = [
            URLQueryItem(name: "amount", value: String(Int(amount.rounded()))),
            URLQueryItem(name: "addInfo", value: content),
            URLQueryItem(name: "accountName", value: bankInfo.accountName),
        ]
        return components?.url
    }
}
