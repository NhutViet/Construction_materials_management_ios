import SwiftUI

struct ReturnSheet: View {
    let invoice: Invoice
    let profile: Profile
    let onReturned: (ReturnCreationResult) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var quantities: [Int: String] = [:]
    @State private var restock: [Int: Bool] = [:]
    @State private var settlement = "debt"
    @State private var notes = ""
    @State private var returnRecords: [ReturnRecord] = []
    @State private var isLoading = true
    @State private var isSaving = false
    @State private var error: String?

    private let service = ReturnService()

    private var returnedByIndex: [Int: Double] {
        var totals: [Int: Double] = [:]
        for record in returnRecords {
            for entry in record.items {
                totals[entry.itemIndex, default: 0] = roundMoney(
                    (totals[entry.itemIndex] ?? 0) + entry.quantity
                )
            }
        }
        return totals
    }

    private var netFactor: Double {
        let subtotal = invoice.subtotal
            ?? roundMoney(invoice.items.reduce(0) { $0 + $1.totalPrice })
        let discount: Double
        if let rate = invoice.discountRate, rate > 0.0001 {
            discount = roundMoney(subtotal * rate / 100)
        } else {
            discount = invoice.discountAmount ?? 0
        }
        return subtotal > 0 ? max(0, (subtotal - discount) / subtotal) : 1
    }

    private var rows: [ReturnRow] {
        invoice.items.enumerated().compactMap { index, item in
            let delivered = item.delivered
            let already = returnedByIndex[index] ?? 0
            let maxReturn = max(0, roundMoney(delivered - already))
            guard delivered > 0 else { return nil }
            let deliveredValue = item.deliveredAmount ?? roundMoney(delivered * item.unitPrice)
            let effectiveUnitPrice = delivered > 0
                ? deliveredValue / delivered
                : item.unitPrice
            return ReturnRow(
                index: index,
                item: item,
                delivered: delivered,
                alreadyReturned: already,
                maxReturn: maxReturn,
                effectiveUnitPrice: roundMoney(effectiveUnitPrice)
            )
        }
    }

    private var selectedDrafts: [ReturnDraft] {
        rows.compactMap { row in
            let value = parseQuantity(quantities[row.index] ?? "")
            guard value > 0 else { return nil }
            return ReturnDraft(
                itemIndex: row.index,
                quantity: value,
                restock: restock[row.index] ?? true
            )
        }
    }

    private var totalReturn: Double {
        roundMoney(
            selectedDrafts.reduce(0) { partial, draft in
                guard let row = rows.first(where: { $0.index == draft.itemIndex }) else { return partial }
                return partial + draft.quantity * row.effectiveUnitPrice * netFactor
            }
        )
    }

    private var totalQuantity: Double {
        roundMoney(selectedDrafts.reduce(0) { $0 + $1.quantity })
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(invoice.invoiceNumber)
                                .font(.headline)
                            Spacer()
                            StatusChip(
                                text: InvoiceStatus.text(invoice.status),
                                color: InvoiceStatus.color(invoice.status)
                            )
                        }
                        Text(invoice.customerName)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text("Chỉ trả được phần đã giao, không vượt quá số còn lại.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .appCard()

                    if isLoading {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                    } else {
                        FormSection(title: "Mặt hàng trả") {
                            if rows.isEmpty {
                                Text("Hóa đơn chưa giao hàng nên chưa thể trả.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            } else {
                                ForEach(rows) { row in
                                    returnRow(row)
                                    if row.index != rows.last?.index {
                                        Divider()
                                    }
                                }
                            }
                        }

                        if !rows.isEmpty {
                            FormSection(title: "Xử lý tiền") {
                                Picker("Hình thức", selection: $settlement) {
                                    Text("Trừ công nợ").tag("debt")
                                    Text("Hoàn tiền mặt").tag("cash")
                                    Text("Chuyển khoản").tag("transfer")
                                    Text("Ghi có lần sau").tag("credit")
                                }
                                .pickerStyle(.menu)
                                .disabled(isSaving)

                                Text("Khoản trả sẽ trừ công nợ trước; phần vượt quá mới xử lý theo lựa chọn.")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }

                            FormSection(title: "Ghi chú") {
                                FormField(
                                    title: "Ghi chú",
                                    placeholder: "Lý do trả hàng (không bắt buộc)",
                                    icon: "text.alignleft",
                                    text: $notes,
                                    axis: .vertical,
                                    lineLimit: 2...4
                                )
                            }

                            VStack(alignment: .leading, spacing: 6) {
                                Text("Tổng tiền trả hàng")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(Formatters.money(totalReturn))
                                    .font(.title3.weight(.bold))
                                    .foregroundStyle(AppTheme.danger)
                                Text("\(Formatters.number(totalQuantity)) đơn vị")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .appCard(padding: 16)
                        }
                    }

                    if let error {
                        ErrorBanner(message: error)
                    }
                }
                .padding(AppTheme.screenPadding)
            }
            .background(AppTheme.background.ignoresSafeArea())
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Trả hàng")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                FormActionBar(
                    saveTitle: "Xác nhận trả hàng",
                    isSaving: isSaving,
                    canSave: !selectedDrafts.isEmpty,
                    onCancel: { dismiss() },
                    onSave: submit
                )
            }
            .interactiveDismissDisabled(isSaving)
            .task { await loadReturns() }
        }
        .presentationDetents([.large])
    }

    @ViewBuilder
    private func returnRow(_ row: ReturnRow) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.item.materialName)
                        .font(.subheadline.weight(.semibold))
                    Text("Đã giao \(Formatters.number(row.delivered)) \(row.item.unitValue) · Có thể trả \(Formatters.number(row.maxReturn)) \(row.item.unitValue)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if row.alreadyReturned > 0 {
                        Text("Đã trả trước đó: \(Formatters.number(row.alreadyReturned)) \(row.item.unitValue)")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.warning)
                    }
                }
                Spacer()
                Text("\(Formatters.money(row.effectiveUnitPrice))/\(row.item.unitValue)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                Text("Trả")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                TextField("SL", text: Binding(
                    get: { quantities[row.index] ?? "" },
                    set: { quantities[row.index] = $0 }
                ))
                .font(.subheadline.weight(.semibold))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(width: 76)
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .background(AppTheme.background, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .disabled(isSaving || row.maxReturn <= 0)

                Text(row.item.unitValue)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                Button {
                    quantities[row.index] = rawQuantity(row.maxReturn)
                } label: {
                    Text("Trả hết")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(AppTheme.primary)
                .disabled(isSaving || row.maxReturn <= 0)
            }

            Toggle(isOn: Binding(
                get: { restock[row.index] ?? true },
                set: { restock[row.index] = $0 }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Nhập lại kho")
                        .font(.caption.weight(.semibold))
                    Text((restock[row.index] ?? true) ? "Hàng còn bán được" : "Hàng hư hỏng, không nhập kho")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .tint(AppTheme.success)
            .disabled(isSaving || row.maxReturn <= 0)
        }
    }

    @MainActor
    private func loadReturns() async {
        isLoading = true
        if let fetched = try? await service.fetchReturnRecords(invoiceId: invoice.id) {
            returnRecords = fetched
        }
        isLoading = false
    }

    private func parseQuantity(_ raw: String) -> Double {
        var cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
        if cleaned.contains(",") {
            cleaned = cleaned
                .replacingOccurrences(of: ".", with: "")
                .replacingOccurrences(of: ",", with: ".")
        }
        return Double(cleaned) ?? 0
    }

    private func rawQuantity(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(value)
    }

    private func submit() {
        error = nil
        guard !selectedDrafts.isEmpty else {
            error = "Vui lòng nhập số lượng trả hàng."
            return
        }

        for draft in selectedDrafts {
            guard let row = rows.first(where: { $0.index == draft.itemIndex }) else { continue }
            if draft.quantity > row.maxReturn + 0.0001 {
                error = "\"\(row.item.materialName)\" chỉ còn \(Formatters.number(row.maxReturn)) \(row.item.unitValue) có thể trả."
                return
            }
        }

        isSaving = true
        Task {
            do {
                let result = try await service.createReturn(
                    invoiceId: invoice.id,
                    drafts: selectedDrafts,
                    settlement: settlement,
                    notes: notes,
                    profile: profile
                )
                onReturned(result)
                dismiss()
            } catch {
                if !error.isCancellation {
                    self.error = error.userFacingMessage
                }
            }
            isSaving = false
        }
    }
}

private struct ReturnRow: Identifiable {
    let index: Int
    let item: InvoiceItem
    let delivered: Double
    let alreadyReturned: Double
    let maxReturn: Double
    let effectiveUnitPrice: Double

    var id: Int { index }
}
