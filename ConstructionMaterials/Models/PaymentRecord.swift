import Foundation

enum PaymentDocumentType: String {
    case invoice
    case stockIn

    var title: String {
        switch self {
        case .invoice: return "Đơn hàng"
        case .stockIn: return "Nhập hàng"
        }
    }

    var icon: String {
        switch self {
        case .invoice: return "doc.text.fill"
        case .stockIn: return "tray.and.arrow.down.fill"
        }
    }
}

struct PaymentRecord: Codable, Identifiable {
    let id: String
    var invoiceId: String?
    var stockInId: String?
    var documentNumber: String
    var counterpartyName: String?
    var amount: Double
    var method: String?
    var notes: String?
    var totalAmount: Double?
    var paidAmountAfter: Double?
    var remainingAfter: Double?
    var paymentStatusAfter: String?
    var paidBy: String?
    var paidByName: String?
    var paidAt: String?
    var createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id = "_id"
        case invoiceId, stockInId, documentNumber, counterpartyName
        case amount, method, notes, totalAmount, paidAmountAfter, remainingAfter
        case paymentStatusAfter, paidBy, paidByName, paidAt, createdAt
    }

    var documentType: PaymentDocumentType {
        invoiceId == nil ? .stockIn : .invoice
    }

    var documentId: String {
        invoiceId ?? stockInId ?? ""
    }

    var counterpartyValue: String {
        let name = counterpartyName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "—" : name
    }

    var remainingValue: Double {
        remainingAfter ?? 0
    }

    var paymentStatusValue: String {
        paymentStatusAfter ?? (remainingValue <= 0.001 ? "paid" : "partial")
    }

    var methodText: String {
        switch method {
        case "cash": return "Tiền mặt"
        case "online": return "Chuyển khoản"
        case "debt": return "Công nợ"
        default: return "—"
        }
    }
}

struct PaymentRecordInsert: Encodable {
    let invoiceId: String?
    let stockInId: String?
    let documentNumber: String
    let counterpartyName: String
    let amount: Double
    let method: String
    let notes: String
    let totalAmount: Double
    let paidAmountAfter: Double
    let remainingAfter: Double
    let paymentStatusAfter: String
    let paidBy: String
    let paidByName: String
    let paidAt: String
    let createdAt: String
}
