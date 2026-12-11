import Foundation

struct ReturnItem: Codable, Identifiable {
    var itemIndex: Int
    var materialId: String?
    var materialName: String
    var unit: String
    var quantity: Double
    var unitPrice: Double
    var totalPrice: Double
    var discountAmount: Double
    var netAmount: Double
    var costPrice: Double
    var costAmount: Double
    var restock: Bool

    var id: Int { itemIndex }
}

struct ReturnRecord: Codable, Identifiable {
    let id: String
    var returnNumber: String
    var invoiceId: String
    var invoiceNumber: String
    var customerName: String?
    var customerPhone: String?
    var returnDate: String?
    var items: [ReturnItem]
    var subtotal: Double?
    var discountAmount: Double?
    var totalAmount: Double?
    var costAmount: Double?
    var debtOffsetAmount: Double?
    var refundAmount: Double?
    var creditAmount: Double?
    var settlement: String?
    var notes: String?
    var createdBy: String?
    var isDeleted: Bool?
    var createdAt: String?
    var updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case id = "_id"
        case returnNumber, invoiceId, invoiceNumber, customerName, customerPhone
        case returnDate, items, subtotal, discountAmount, totalAmount, costAmount
        case debtOffsetAmount, refundAmount, creditAmount, settlement, notes
        case createdBy, isDeleted, createdAt, updatedAt
    }

    var totalValue: Double { totalAmount ?? 0 }
    var refundValue: Double { refundAmount ?? 0 }
    var creditValue: Double { creditAmount ?? 0 }
    var debtOffsetValue: Double { debtOffsetAmount ?? 0 }
    var totalQuantity: Double { items.reduce(0) { $0 + $1.quantity } }

    var settlementText: String {
        switch settlement {
        case "cash": return "Hoàn tiền mặt"
        case "transfer": return "Chuyển khoản"
        case "credit": return "Ghi có lần sau"
        default: return "Trừ công nợ"
        }
    }
}

struct ReturnDraft {
    let itemIndex: Int
    let quantity: Double
    let restock: Bool
}

struct ReturnRecordInsert: Encodable {
    let returnNumber: String
    let invoiceId: String
    let invoiceNumber: String
    let customerName: String
    let customerPhone: String
    let returnDate: String
    let items: [ReturnItem]
    let subtotal: Double
    let discountAmount: Double
    let totalAmount: Double
    let costAmount: Double
    let debtOffsetAmount: Double
    let refundAmount: Double
    let creditAmount: Double
    let settlement: String
    let notes: String
    let createdBy: String
    let isDeleted: Bool
    let createdAt: String
    let updatedAt: String
}

struct ReturnCreationResult {
    let record: ReturnRecord
    let invoice: Invoice
}
