import Foundation
import Supabase

struct ReturnService {
    private var client: SupabaseClient { SupabaseManager.shared.client }
    private var invoiceService = InvoiceService()
    private var materialService = MaterialService()

    func fetchReturnRecords(invoiceId: String) async throws -> [ReturnRecord] {
        let records: [ReturnRecord] = try await client
            .from("return_records")
            .select()
            .eq("invoiceId", value: invoiceId)
            .eq("isDeleted", value: false)
            .order("returnDate", ascending: false)
            .execute()
            .value
        return records
    }

    func fetchAllReturnRecords() async throws -> [ReturnRecord] {
        let records: [ReturnRecord] = try await client
            .from("return_records")
            .select()
            .eq("isDeleted", value: false)
            .order("returnDate", ascending: false)
            .limit(1000)
            .execute()
            .value
        return records
    }

    /// Trả hàng theo từng dòng đã giao. Hóa đơn gốc giữ nguyên lịch sử;
    /// phiếu trả hàng là chứng từ giảm trừ doanh thu và (nếu còn bán được) hoàn kho.
    func createReturn(
        invoiceId: String,
        drafts: [ReturnDraft],
        settlement: String,
        notes: String,
        profile: Profile
    ) async throws -> ReturnCreationResult {
        let invoice = try await invoiceService.fetchInvoice(id: invoiceId)
        guard !invoice.isCancelled else {
            throw InvoiceServiceError.cancelled
        }
        let requested = drafts
            .filter { $0.quantity > 0 }
            .sorted { $0.itemIndex < $1.itemIndex }
        guard !requested.isEmpty else {
            throw InvoiceServiceError.message("Vui lòng nhập số lượng trả hàng.")
        }

        let previousReturns = (try? await fetchReturnRecords(invoiceId: invoiceId)) ?? []
        var returnedByIndex: [Int: Double] = [:]
        for record in previousReturns {
            for entry in record.items {
                returnedByIndex[entry.itemIndex, default: 0] = roundMoney(
                    (returnedByIndex[entry.itemIndex] ?? 0) + entry.quantity
                )
            }
        }

        let materials = (try? await materialService.fetchMaterials()) ?? []
        let costByMaterial = Dictionary(uniqueKeysWithValues: materials.map { ($0.id, $0.importCost ?? 0) })
        let stockByMaterial = Dictionary(uniqueKeysWithValues: materials.map { ($0.id, $0.quantityValue) })

        let subtotalOrdered = invoice.subtotal
            ?? roundMoney(invoice.items.reduce(0) { $0 + $1.totalPrice })
        let invoiceDiscount: Double
        if let rate = invoice.discountRate, rate > 0.0001 {
            invoiceDiscount = roundMoney(subtotalOrdered * rate / 100)
        } else {
            invoiceDiscount = invoice.discountAmount ?? 0
        }
        let netFactor = subtotalOrdered > 0
            ? max(0, (subtotalOrdered - invoiceDiscount) / subtotalOrdered)
            : 1

        var returnItems: [ReturnItem] = []
        var restockByMaterial: [String: Double] = [:]
        var touched = Set<Int>()

        for draft in requested {
            guard !touched.contains(draft.itemIndex) else {
                throw InvoiceServiceError.message("Mỗi mặt hàng chỉ được nhập một lần.")
            }
            touched.insert(draft.itemIndex)

            guard invoice.items.indices.contains(draft.itemIndex) else {
                throw InvoiceServiceError.invalidItem
            }
            let item = invoice.items[draft.itemIndex]
            let already = returnedByIndex[draft.itemIndex] ?? 0
            let maxReturn = max(0, roundMoney(item.delivered - already))
            guard draft.quantity <= maxReturn + 0.0001 else {
                throw InvoiceServiceError.message(
                    "\"\(item.materialName)\" chỉ còn \(Formatters.number(maxReturn)) \(item.unitValue) có thể trả (đã giao \(Formatters.number(item.delivered)), đã trả \(Formatters.number(already)))."
                )
            }

            let deliveredAmount = item.deliveredAmount ?? roundMoney(item.delivered * item.unitPrice)
            let effectiveUnitPrice = item.delivered > 0 ? deliveredAmount / item.delivered : item.unitPrice
            let gross = roundMoney(effectiveUnitPrice * draft.quantity)
            let net = roundMoney(gross * netFactor)
            let discountShare = roundMoney(gross - net)
            let costPrice = costByMaterial[item.materialId ?? ""] ?? 0
            let costAmount = draft.restock ? roundMoney(costPrice * draft.quantity) : 0

            returnItems.append(
                ReturnItem(
                    itemIndex: draft.itemIndex,
                    materialId: item.materialId,
                    materialName: item.materialName,
                    unit: item.unitValue,
                    quantity: draft.quantity,
                    unitPrice: roundMoney(effectiveUnitPrice),
                    totalPrice: gross,
                    discountAmount: discountShare,
                    netAmount: net,
                    costPrice: roundMoney(costPrice),
                    costAmount: costAmount,
                    restock: draft.restock
                )
            )

            if draft.restock, let materialId = item.materialId, !materialId.isEmpty {
                restockByMaterial[materialId, default: 0] += draft.quantity
            }
        }

        let subtotal = roundMoney(returnItems.reduce(0) { $0 + $1.totalPrice })
        let discountAmount = roundMoney(returnItems.reduce(0) { $0 + $1.discountAmount })
        let totalAmount = roundMoney(returnItems.reduce(0) { $0 + $1.netAmount })
        let costAmount = roundMoney(returnItems.reduce(0) { $0 + $1.costAmount })

        let remaining = invoice.remainingValue
        let debtOffsetAmount = roundMoney(min(totalAmount, max(0, remaining)))
        let excess = roundMoney(max(0, totalAmount - debtOffsetAmount))
        let settlementValue = ["cash", "transfer", "credit"].contains(settlement) ? settlement : "credit"
        let refundAmount = excess > 0 && (settlementValue == "cash" || settlementValue == "transfer") ? excess : 0
        let creditAmount = excess > 0 && settlementValue == "credit" ? excess : 0
        let settlementFinal = excess > 0 ? settlementValue : "debt"

        let now = Formatters.nowIso()
        let suffix = String(Int(Date().timeIntervalSince1970 * 1000)).suffix(8)
        let payload = ReturnRecordInsert(
            returnNumber: "TH-\(suffix)",
            invoiceId: invoice.id,
            invoiceNumber: invoice.invoiceNumber,
            customerName: invoice.customerName,
            customerPhone: invoice.customerPhone ?? "",
            returnDate: now,
            items: returnItems,
            subtotal: subtotal,
            discountAmount: discountAmount,
            totalAmount: totalAmount,
            costAmount: costAmount,
            debtOffsetAmount: debtOffsetAmount,
            refundAmount: refundAmount,
            creditAmount: creditAmount,
            settlement: settlementFinal,
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
            createdBy: profile.id,
            isDeleted: false,
            createdAt: now,
            updatedAt: now
        )

        let record: ReturnRecord = try await client
            .from("return_records")
            .insert(payload)
            .select()
            .single()
            .execute()
            .value

        let newTotal = max(0, roundMoney(invoice.totalValue - totalAmount))
        var newPaid = invoice.paidValue
        if excess > 0 {
            newPaid = max(0, roundMoney(newPaid - excess))
        }
        newPaid = min(newPaid, newTotal)
        let payment = PaymentResult(paid: newPaid, total: newTotal)

        // returnedAmount/returnedCost phải cộng dồn; đọc lại giá trị hiện có trên hóa đơn.
        let currentReturned = try await fetchInvoiceReturned(id: invoice.id)
        let payloadWithTotals = ReturnInvoicePayload(
            totalAmount: newTotal,
            paidAmount: payment.paid,
            remainingAmount: payment.remaining,
            paymentStatus: payment.status,
            returnedAmount: roundMoney(currentReturned.amount + totalAmount),
            returnedCost: roundMoney(currentReturned.cost + costAmount),
            updatedAt: now
        )

        let updated: Invoice
        do {
            updated = try await client
                .from("invoices")
                .update(payloadWithTotals)
                .eq("_id", value: invoice.id)
                .select()
                .single()
                .execute()
                .value
        } catch {
            try? await client.from("return_records").delete().eq("_id", value: record.id).execute()
            throw error
        }

        for (materialId, quantity) in restockByMaterial {
            let current = stockByMaterial[materialId] ?? 0
            try await materialService.updateQuantity(id: materialId, quantity: current + quantity)
        }

        NotificationCenter.default.post(name: .invoicesDidChange, object: nil)
        return ReturnCreationResult(record: record, invoice: updated)
    }

    private func fetchInvoiceReturned(id: String) async throws -> (amount: Double, cost: Double) {
        struct ReturnedRow: Decodable {
            let returnedAmount: Double?
            let returnedCost: Double?
        }
        let rows: [ReturnedRow] = try await client
            .from("invoices")
            .select("returnedAmount,returnedCost")
            .eq("_id", value: id)
            .limit(1)
            .execute()
            .value
        return (rows.first?.returnedAmount ?? 0, rows.first?.returnedCost ?? 0)
    }
}

private struct ReturnInvoicePayload: Encodable {
    let totalAmount: Double
    let paidAmount: Double
    let remainingAmount: Double
    let paymentStatus: String
    let returnedAmount: Double
    let returnedCost: Double
    let updatedAt: String
}
