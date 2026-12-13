import SwiftUI

struct OrderDetailView: View {
    let invoiceId: String

    @EnvironmentObject private var auth: AuthStore
    @State private var invoice: Invoice?
    @State private var records: [DeliveryRecord] = []
    @State private var paymentRecords: [PaymentRecord] = []
    @State private var returnRecords: [ReturnRecord] = []
    @State private var isLoading = true
    @State private var error: String?
    @State private var showDeliverySheet = false
    @State private var showPaymentSheet = false
    @State private var showPaymentHistory = false
    @State private var showEditSheet = false
    @State private var showCancelConfirm = false
    @State private var showReturnSheet = false
    @State private var busyItemIndex: Int?

    private let service = InvoiceService()
    private let paymentService = PaymentService()
    private let returnService = ReturnService()

    private var batches: [DeliveryBatch] {
        DeliveryBatch.group(records)
    }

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

    private var totalReturned: Double {
        roundMoney(returnRecords.reduce(0) { $0 + $1.totalValue })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let error {
                    ErrorBanner(message: error)
                }

                if let invoice {
                    customerCard(invoice)
                    totalsCard(invoice)
                    paymentHistoryButton(invoice)
                    if invoice.items.contains(where: { $0.delivered > 0 }) {
                        returnButton(invoice)
                    }
                    itemsSection(invoice)
                    returnsSection
                    historySection
                } else if isLoading {
                    LoadingStateView()
                } else {
                    EmptyStateView(
                        icon: "doc.text",
                        title: "Không tìm thấy hóa đơn",
                        message: "Hóa đơn có thể đã bị xóa."
                    )
                }
            }
            .padding(AppTheme.screenPadding)
        }
        .background(AppTheme.background.ignoresSafeArea())
        .navigationTitle(invoice?.invoiceNumber ?? "Chi tiết")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .refreshable { await load() }
        .task { await load() }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let invoice {
                OrderActionBar(
                    canDeliver: invoice.canDeliver,
                    canPay: invoice.remainingValue > 0 && !invoice.isCancelled,
                    isCancelled: invoice.isCancelled,
                    onDeliver: { showDeliverySheet = true },
                    onPay: { showPaymentSheet = true },
                    onEdit: { showEditSheet = true },
                    onCancel: { showCancelConfirm = true }
                )
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(AppTheme.background.ignoresSafeArea(edges: .bottom))
            }
        }
        .sheet(isPresented: $showDeliverySheet) {
            if let invoice, let profile = auth.profile {
                DeliverySheet(invoice: invoice, profile: profile) { updated in
                    self.invoice = updated
                    notifyInvoiceChanged()
                    Task { await loadRecords() }
                }
            }
        }
        .sheet(isPresented: $showPaymentSheet) {
            if let invoice {
                PaymentSheet(invoice: invoice) { updated in
                    self.invoice = updated
                    notifyInvoiceChanged()
                    Task { await loadPayments() }
                }
            }
        }
        .sheet(isPresented: $showPaymentHistory) {
            if let invoice {
                OrderPaymentHistorySheet(invoice: invoice, records: paymentRecords)
            }
        }
        .sheet(isPresented: $showReturnSheet) {
            if let invoice, let profile = auth.profile {
                ReturnSheet(invoice: invoice, profile: profile) { result in
                    self.invoice = result.invoice
                    if !returnRecords.contains(where: { $0.id == result.record.id }) {
                        returnRecords.insert(result.record, at: 0)
                    }
                    notifyInvoiceChanged()
                }
            }
        }
        .sheet(isPresented: $showEditSheet) {
            if let invoice {
                EditInvoiceView(invoice: invoice) { updated in
                    self.invoice = updated
                    notifyInvoiceChanged()
                    Task { await loadPayments() }
                }
            }
        }
        .confirmationDialog(
            "Hủy hóa đơn này?",
            isPresented: $showCancelConfirm,
            titleVisibility: .visible
        ) {
            Button("Hủy hóa đơn", role: .destructive) {
                Task { await cancelInvoice() }
            }
            Button("Giữ lại", role: .cancel) {}
        } message: {
            Text("Hóa đơn đã hủy sẽ không thể giao hàng tiếp.")
        }
    }

    private func customerCard(_ invoice: Invoice) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(invoice.customerName)
                    .font(.headline)
                Spacer()
                StatusChip(
                    text: InvoiceStatus.text(invoice.status),
                    color: InvoiceStatus.color(invoice.status)
                )
            }
            DetailInfoRow(label: "Số hóa đơn", value: invoice.invoiceNumber)
            DetailInfoRow(label: "Điện thoại", value: invoice.customerPhoneValue)
            DetailInfoRow(label: "Địa chỉ", value: invoice.customerAddressValue)
            if let deliveryDate = invoice.deliveryDate, !deliveryDate.isEmpty {
                DetailInfoRow(label: "Ngày giao", value: Formatters.date(deliveryDate))
            }
            DetailInfoRow(
                label: "Thanh toán",
                value: PaymentStatus.text(invoice.paymentStatus),
                valueColor: PaymentStatus.color(invoice.paymentStatus)
            )
            if let notes = invoice.notes?.trimmingCharacters(in: .whitespacesAndNewlines), !notes.isEmpty {
                DetailInfoRow(label: "Ghi chú", value: notes)
            }
        }
        .appCard()
    }

    private func totalsCard(_ invoice: Invoice) -> some View {
        let discount = discountValue(for: invoice)
        return VStack(alignment: .leading, spacing: 12) {
            Text("Tổng quan")
                .font(.headline)

            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                spacing: 12
            ) {
                DetailMetric(title: "Tổng tiền", value: Formatters.money(invoice.totalValue), color: AppTheme.primary)
                DetailMetric(title: "Đã thanh toán", value: Formatters.money(invoice.paidValue), color: AppTheme.success)
                DetailMetric(title: "Còn lại", value: Formatters.money(invoice.remainingValue), color: AppTheme.danger)
                DetailMetric(title: "Đã giao", value: Formatters.money(invoice.items.reduce(0) { $0 + ($1.deliveredAmount ?? 0) }), color: AppTheme.info)
                if discount > 0 {
                    DetailMetric(title: "Giảm giá", value: "-\(Formatters.money(discount))", color: AppTheme.warning)
                }
            }
        }
        .appCard()
    }

    /// Hóa đơn mới lưu số tiền giảm cố định; hóa đơn cũ có thể còn dùng %.
    private func discountValue(for invoice: Invoice) -> Double {
        if let amount = invoice.discountAmount, amount > 0 {
            return roundMoney(amount)
        }
        if let rate = invoice.discountRate, rate > 0 {
            let subtotal = invoice.subtotal ?? roundMoney(invoice.items.reduce(0) { $0 + $1.totalPrice })
            return roundMoney(subtotal * rate / 100)
        }
        return 0
    }

    private func itemsSection(_ invoice: Invoice) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Mặt hàng")

            ForEach(Array(invoice.items.enumerated()), id: \.offset) { index, item in
                OrderItemCard(
                    item: item,
                    returnedQuantity: returnedByIndex[index] ?? 0,
                    isLocked: item.isLocked,
                    isBusy: busyItemIndex == index,
                    isDisabled: invoice.isCancelled
                ) { locked in
                    Task { await toggleLock(index: index, locked: locked) }
                }
            }
        }
    }

    private func paymentHistoryButton(_ invoice: Invoice) -> some View {
        Button {
            showPaymentHistory = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "creditcard.fill")
                    .font(.headline)
                    .foregroundStyle(AppTheme.primary)
                    .frame(width: 38, height: 38)
                    .background(AppTheme.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text("Lịch sử thanh toán")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(
                        paymentRecords.isEmpty
                            ? "Chưa có lần thanh toán nào"
                            : "\(paymentRecords.count) lần · Đã thanh toán \(Formatters.money(invoice.paidValue))"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .appCard(padding: 14)
        }
        .buttonStyle(.plain)
    }

    private func returnButton(_ invoice: Invoice) -> some View {
        Button {
            showReturnSheet = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "arrow.uturn.backward.circle.fill")
                    .font(.headline)
                    .foregroundStyle(AppTheme.warning)
                    .frame(width: 38, height: 38)
                    .background(AppTheme.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text("Trả hàng")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(
                        returnRecords.isEmpty
                            ? "Chọn mặt hàng đã giao và nhập số lượng trả"
                            : "Đã trả \(returnRecords.count) lần · \(Formatters.money(totalReturned))"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .appCard(padding: 14)
        }
        .buttonStyle(.plain)
        .disabled(invoice.isCancelled)
        .opacity(invoice.isCancelled ? 0.6 : 1)
    }

    private var returnsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Lịch sử trả hàng")

            if returnRecords.isEmpty {
                Text("Chưa có lần trả hàng nào.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .appCard()
            } else {
                ForEach(returnRecords) { record in
                    ReturnRecordCard(record: record)
                }
            }
        }
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Lịch sử giao hàng")

            if batches.isEmpty {
                Text("Chưa có lần giao hàng nào.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .appCard()
            } else {
                ForEach(batches) { batch in
                    DeliveryBatchCard(batch: batch)
                }
            }
        }
    }

    @MainActor
    private func load() async {
        isLoading = true
        error = nil
        do {
            async let invoiceTask = service.fetchInvoice(id: invoiceId)
            async let recordsTask = service.fetchDeliveryRecords(invoiceId: invoiceId)
            async let paymentsTask = paymentService.fetchPaymentRecords(invoiceId: invoiceId)
            async let returnsTask = returnService.fetchReturnRecords(invoiceId: invoiceId)
            invoice = try await invoiceTask
            records = try await recordsTask
            paymentRecords = (try? await paymentsTask) ?? []
            returnRecords = (try? await returnsTask) ?? []
        } catch {
            if !error.isCancellation {
                self.error = error.userFacingMessage
            }
        }
        isLoading = false
        #if DEBUG
        if invoice != nil, let screen = ProcessInfo.processInfo.environment["IOS_TEST_SCREEN"] {
            switch screen {
            case "editInvoice": showEditSheet = true
            case "payment": showPaymentSheet = true
            case "paymentHistory": showPaymentHistory = true
            case "delivery": showDeliverySheet = true
            default: break
            }
        }
        #endif
    }

    @MainActor
    private func loadRecords() async {
        guard let invoice else { return }
        if let fetched = try? await service.fetchDeliveryRecords(invoiceId: invoice.id) {
            records = fetched
        }
    }

    @MainActor
    private func loadPayments() async {
        guard let invoice else { return }
        if let fetched = try? await paymentService.fetchPaymentRecords(invoiceId: invoice.id) {
            paymentRecords = fetched
        }
    }

    @MainActor
    private func toggleLock(index: Int, locked: Bool) async {
        guard let invoice else { return }
        busyItemIndex = index
        error = nil
        do {
            self.invoice = try await service.updatePriceLock(
                invoice: invoice,
                itemIndex: index,
                locked: locked
            )
            notifyInvoiceChanged()
        } catch {
            if !error.isCancellation {
                self.error = error.userFacingMessage
            }
        }
        busyItemIndex = nil
    }

    @MainActor
    private func cancelInvoice() async {
        guard let invoice else { return }
        error = nil
        do {
            self.invoice = try await service.updateStatus(invoice: invoice, status: "cancelled")
            notifyInvoiceChanged()
        } catch {
            if !error.isCancellation {
                self.error = error.userFacingMessage
            }
        }
    }

    private func notifyInvoiceChanged() {
        NotificationCenter.default.post(name: .invoicesDidChange, object: nil)
    }
}

private struct DetailInfoRow: View {
    let label: String
    let value: String
    var valueColor: Color = AppTheme.muted

    var body: some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(width: 90, alignment: .leading)
            Text(value)
                .font(.footnote.weight(.medium))
                .foregroundStyle(valueColor)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct DetailMetric: View {
    let title: String
    let value: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.footnote.weight(.bold))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(color.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private struct OrderItemCard: View {
    let item: InvoiceItem
    let returnedQuantity: Double
    let isLocked: Bool
    let isBusy: Bool
    let isDisabled: Bool
    let onToggleLock: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.materialName)
                        .font(.subheadline.weight(.semibold))
                    Text("Đặt \(Formatters.number(item.quantity)) \(item.unitValue) · Đã giao \(Formatters.number(item.delivered))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if returnedQuantity > 0 {
                        Text("Đã trả \(Formatters.number(returnedQuantity)) \(item.unitValue) · Còn \(Formatters.number(max(0, item.delivered - returnedQuantity))) \(item.unitValue)")
                            .font(.caption2)
                            .foregroundStyle(AppTheme.warning)
                    }
                }
                Spacer()
                StatusChip(
                    text: DeliveryStatus.text(item.computedDeliveryStatus),
                    color: DeliveryStatus.color(item.computedDeliveryStatus)
                )
            }

            ProgressView(value: item.progress)
                .tint(item.isFullyDelivered ? AppTheme.success : AppTheme.primary)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Đơn giá")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(Formatters.money(item.unitPrice))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.primary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Thành tiền")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(Formatters.money(item.totalPrice))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(AppTheme.success)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Còn lại")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("\(Formatters.number(item.remaining)) \(item.unitValue)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(item.remaining == 0 ? AppTheme.success : AppTheme.warning)
                }
            }

            Toggle(isOn: Binding(
                get: { isLocked },
                set: { onToggleLock($0) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Chốt giá")
                        .font(.caption.weight(.semibold))
                    Text(isLocked ? "Đang giữ giá gốc" : "Giá theo vật tư hiện tại")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .tint(AppTheme.success)
            .disabled(isBusy || isDisabled)
        }
        .appCard(padding: 14)
        .opacity(isBusy ? 0.7 : 1)
    }
}

private struct ReturnRecordCard: View {
    let record: ReturnRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.returnNumber)
                        .font(.caption.weight(.bold))
                    Text(Formatters.dateTime(record.returnDate))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(Formatters.money(record.totalValue))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AppTheme.danger)
            }

            ForEach(record.items) { entry in
                HStack {
                    Text(entry.materialName)
                        .font(.caption)
                    Text("\(Formatters.number(entry.quantity)) \(entry.unit)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !entry.restock {
                        Text("Hư hỏng")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(AppTheme.danger)
                    }
                    Text(Formatters.money(entry.netAmount))
                        .font(.caption.weight(.semibold))
                }
            }

            HStack(spacing: 10) {
                Text(record.settlementText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if record.debtOffsetValue > 0 {
                    Text("Trừ nợ \(Formatters.money(record.debtOffsetValue))")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.success)
                }
                if record.refundValue > 0 {
                    Text("Hoàn \(Formatters.money(record.refundValue))")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.warning)
                }
                if record.creditValue > 0 {
                    Text("Ghi có \(Formatters.money(record.creditValue))")
                        .font(.caption2)
                        .foregroundStyle(AppTheme.info)
                }
            }

            if let notes = record.notes, !notes.isEmpty {
                Text("Ghi chú: \(notes)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .appCard(padding: 14)
    }
}

private struct DeliveryBatchCard: View {
    let batch: DeliveryBatch

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Formatters.dateTime(batch.deliveredAt))
                        .font(.caption.weight(.semibold))
                    if let name = batch.deliveredByName, !name.isEmpty {
                        Text(name)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Text("\(Formatters.number(batch.totalQuantity)) đơn vị")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AppTheme.primary)
            }

            ForEach(batch.items) { record in
                HStack {
                    Text(record.materialName)
                        .font(.caption)
                    Spacer()
                    Text("\(Formatters.number(record.quantity)) \(record.unit ?? "")")
                        .font(.caption.weight(.semibold))
                }
            }

            if let notes = batch.notes, !notes.isEmpty {
                Text("Ghi chú: \(notes)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .appCard(padding: 14)
    }
}
