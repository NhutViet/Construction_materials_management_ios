import SwiftUI

struct OrderDetailView: View {
    let invoiceId: String

    @EnvironmentObject private var auth: AuthStore
    @State private var invoice: Invoice?
    @State private var records: [DeliveryRecord] = []
    @State private var paymentRecords: [PaymentRecord] = []
    @State private var isLoading = true
    @State private var error: String?
    @State private var showDeliverySheet = false
    @State private var showPaymentSheet = false
    @State private var showEditSheet = false
    @State private var showCancelConfirm = false
    @State private var busyItemIndex: Int?

    private let service = InvoiceService()
    private let paymentService = PaymentService()

    private var batches: [DeliveryBatch] {
        DeliveryBatch.group(records)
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
                    itemsSection(invoice)
                    paymentSection(invoice)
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
        }
        .appCard()
    }

    private func totalsCard(_ invoice: Invoice) -> some View {
        VStack(alignment: .leading, spacing: 12) {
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
            }
        }
        .appCard()
    }

    private func itemsSection(_ invoice: Invoice) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Mặt hàng")

            ForEach(Array(invoice.items.enumerated()), id: \.offset) { index, item in
                OrderItemCard(
                    item: item,
                    isLocked: item.isLocked,
                    isBusy: busyItemIndex == index,
                    isDisabled: invoice.isCancelled
                ) { locked in
                    Task { await toggleLock(index: index, locked: locked) }
                }
            }
        }
    }

    private func paymentSection(_ invoice: Invoice) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Lịch sử thanh toán (\(paymentRecords.count))")

            if paymentRecords.isEmpty {
                Text(
                    invoice.paidValue > 0
                        ? "Các khoản thanh toán trước đây chưa được ghi lịch sử chi tiết."
                        : "Chưa có lần thanh toán nào."
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .appCard()
            } else {
                ForEach(paymentRecords) { record in
                    OrderPaymentRecordCard(record: record)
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
            invoice = try await invoiceTask
            records = try await recordsTask
            paymentRecords = (try? await paymentsTask) ?? []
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

private struct OrderPaymentRecordCard: View {
    let record: PaymentRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(Formatters.money(record.amount))
                        .font(.headline.weight(.bold))
                        .foregroundStyle(AppTheme.success)
                    Text(Formatters.dateTime(record.paidAt ?? record.createdAt))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                StatusChip(
                    text: PaymentStatus.text(record.paymentStatusValue),
                    color: PaymentStatus.color(record.paymentStatusValue)
                )
            }

            HStack(spacing: 12) {
                Label(record.methodText, systemImage: "creditcard")
                if let name = record.paidByName, !name.isEmpty {
                    Label(name, systemImage: "person")
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Còn lại")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(Formatters.money(record.remainingValue))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(record.remainingValue > 0 ? AppTheme.danger : AppTheme.success)
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)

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
