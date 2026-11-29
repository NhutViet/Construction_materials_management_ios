import SwiftUI

struct PaymentHistoryView: View {
    @State private var invoices: [Invoice] = []
    @State private var stockIns: [StockIn] = []
    @State private var searchText = ""
    @State private var filters: [String: String] = [:]
    @State private var isLoading = true
    @State private var error: String?
    @State private var showFilters = false

    private let invoiceService = InvoiceService()
    private let stockInService = StockInService()

    private var entries: [PaymentHistoryEntry] {
        invoices.map(PaymentHistoryEntry.init(invoice:))
            + stockIns.map(PaymentHistoryEntry.init(stockIn:))
    }

    private var filterSections: [AppFilterSection] {
        [
            AppFilterSection(
                key: "type",
                title: "Loại phiếu",
                options: [
                    AppFilterOption(value: "", title: "Tất cả"),
                    AppFilterOption(value: PaymentHistoryEntry.Kind.invoice.rawValue, title: "Đơn hàng"),
                    AppFilterOption(value: PaymentHistoryEntry.Kind.stockIn.rawValue, title: "Nhập hàng"),
                ]
            ),
            AppFilterSection(
                key: "payment",
                title: "Trạng thái thanh toán",
                options: AppPaymentFilter.options
            ),
            AppFilterSection(
                key: "date",
                title: "Thời gian cập nhật",
                options: AppFilterDateRange.options
            ),
        ]
    }

    private var filteredEntries: [PaymentHistoryEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let type = filters["type"] ?? ""
        let payment = filters["payment"] ?? ""
        let dateRange = filters["date"] ?? ""

        return entries
            .filter { entry in
                let matchesType = type.isEmpty || entry.kind.rawValue == type
                let matchesPayment = payment.isEmpty || entry.paymentStatusValue == payment
                let matchesDate = AppFilterDateRange.matches(entry.updatedAt, value: dateRange)
                let matchesSearch = query.isEmpty
                    || entry.documentNumber.localizedCaseInsensitiveContains(query)
                    || entry.counterparty.localizedCaseInsensitiveContains(query)
                    || (entry.phone ?? "").localizedCaseInsensitiveContains(query)
                return matchesType && matchesPayment && matchesDate && matchesSearch
            }
            .sorted { ($0.updatedAt ?? "") > ($1.updatedAt ?? "") }
    }

    private var invoiceReceivable: Double {
        invoices.filter { !$0.isCancelled }.reduce(0) { $0 + $1.remainingValue }
    }

    private var stockInPayable: Double {
        stockIns.reduce(0) { $0 + $1.remainingValue }
    }

    private var invoiceCollected: Double {
        invoices.reduce(0) { $0 + $1.paidValue }
    }

    private var stockInPaid: Double {
        stockIns.reduce(0) { $0 + $1.paidValue }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !entries.isEmpty {
                    summaryCard
                }

                if !entries.isEmpty {
                    AppFilterBar(
                        sections: filterSections,
                        values: $filters,
                        onOpen: { showFilters = true }
                    )
                }

                if let error {
                    ErrorBanner(message: error)
                }

                if isLoading && entries.isEmpty {
                    LoadingStateView(message: "Đang tải lịch sử thanh toán...")
                } else if entries.isEmpty {
                    EmptyStateView(
                        icon: "creditcard",
                        title: "Chưa có dữ liệu thanh toán",
                        message: "Thanh toán của đơn hàng và phiếu nhập sẽ xuất hiện tại đây."
                    )
                } else if filteredEntries.isEmpty {
                    EmptyStateView(
                        icon: "doc.text.magnifyingglass",
                        title: "Không có khoản thanh toán phù hợp",
                        message: "Thử đổi từ khóa tìm kiếm hoặc bộ lọc."
                    )
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(filteredEntries) { entry in
                            NavigationLink {
                                destination(for: entry)
                            } label: {
                                PaymentHistoryCard(entry: entry)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(AppTheme.screenPadding)
        }
        .background(AppTheme.background.ignoresSafeArea())
        .navigationTitle("Lịch sử thanh toán")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $searchText,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "Tìm mã phiếu, khách hàng, nhà cung cấp"
        )
        .refreshable { await load() }
        .task { if entries.isEmpty { await load() } }
        .onReceive(NotificationCenter.default.publisher(for: .invoicesDidChange)) { _ in
            Task { await load() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .stockInsDidChange)) { _ in
            Task { await load() }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await load() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(isLoading)
            }
        }
        .sheet(isPresented: $showFilters) {
            AppFilterSheet(
                title: "Lọc thanh toán",
                sections: filterSections,
                values: $filters
            )
        }
    }

    private var summaryCard: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                PaymentSummaryMetric(
                    title: "Phải thu",
                    value: Formatters.money(invoiceReceivable),
                    icon: "arrow.down.left.circle.fill",
                    color: AppTheme.danger
                )
                PaymentSummaryMetric(
                    title: "Phải trả",
                    value: Formatters.money(stockInPayable),
                    icon: "arrow.up.right.circle.fill",
                    color: AppTheme.warning
                )
            }

            HStack(spacing: 10) {
                PaymentSummaryMetric(
                    title: "Đã thu",
                    value: Formatters.money(invoiceCollected),
                    icon: "checkmark.circle.fill",
                    color: AppTheme.success
                )
                PaymentSummaryMetric(
                    title: "Đã trả",
                    value: Formatters.money(stockInPaid),
                    icon: "checkmark.circle.fill",
                    color: AppTheme.info
                )
            }
        }
        .appCard()
    }

    @ViewBuilder
    private func destination(for entry: PaymentHistoryEntry) -> some View {
        switch entry.kind {
        case .invoice:
            OrderDetailView(invoiceId: entry.documentId)
        case .stockIn:
            StockInDetailView(stockInId: entry.documentId)
        }
    }

    @MainActor
    private func load() async {
        isLoading = true
        error = nil
        do {
            async let invoiceTask = invoiceService.fetchInvoices()
            async let stockInTask = stockInService.fetchStockIns()
            invoices = try await invoiceTask
            stockIns = try await stockInTask
        } catch {
            if !error.isCancellation {
                self.error = error.userFacingMessage
            }
        }
        isLoading = false
    }
}

struct PaymentHistoryEntry: Identifiable {
    enum Kind: String {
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

        var color: Color {
            switch self {
            case .invoice: return AppTheme.primary
            case .stockIn: return AppTheme.info
            }
        }
    }

    let id: String
    let kind: Kind
    let documentId: String
    let documentNumber: String
    let counterparty: String
    let phone: String?
    let total: Double
    let paid: Double
    let remaining: Double
    let paymentStatus: String?
    let updatedAt: String?
    let method: String?
    let notes: String?

    var paymentStatusValue: String { paymentStatus ?? "unpaid" }

    init(invoice: Invoice) {
        id = "invoice-\(invoice.id)"
        kind = .invoice
        documentId = invoice.id
        documentNumber = invoice.invoiceNumber
        counterparty = invoice.customerName
        phone = invoice.customerPhone
        total = invoice.totalValue
        paid = invoice.paidValue
        remaining = invoice.remainingValue
        paymentStatus = invoice.paymentStatus
        updatedAt = invoice.updatedAt ?? invoice.createdAt
        method = PaymentHistoryEntry.methodText(invoice.paymentMethod)
        notes = invoice.notes
    }

    init(stockIn: StockIn) {
        id = "stockin-\(stockIn.id)"
        kind = .stockIn
        documentId = stockIn.id
        documentNumber = stockIn.stockInNumber
        counterparty = stockIn.supplierValue
        phone = stockIn.supplierPhone
        total = stockIn.totalValue
        paid = stockIn.paidValue
        remaining = stockIn.remainingValue
        paymentStatus = stockIn.paymentStatus
        updatedAt = stockIn.updatedAt ?? stockIn.receivedDate ?? stockIn.createdAt
        method = nil
        notes = stockIn.paymentNotes?.isEmpty == false ? stockIn.paymentNotes : stockIn.notes
    }

    private static func methodText(_ value: String?) -> String? {
        switch value {
        case "cash": return "Tiền mặt"
        case "online": return "Chuyển khoản"
        case "debt": return "Công nợ"
        default: return nil
        }
    }
}

private struct PaymentSummaryMetric: View {
    let title: String
    let value: String
    let icon: String
    let color: Color

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.headline)
                .foregroundStyle(color)
                .frame(width: 34, height: 34)
                .background(color.opacity(0.12), in: Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(color.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct PaymentHistoryCard: View {
    let entry: PaymentHistoryEntry

    private var paidTitle: String {
        entry.kind == .invoice ? "Đã thu" : "Đã trả"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                HStack(spacing: 8) {
                    Image(systemName: entry.kind.icon)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(entry.kind.color)
                        .frame(width: 28, height: 28)
                        .background(entry.kind.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.kind.title)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(entry.kind.color)
                        Text(entry.documentNumber)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(AppTheme.primary)
                    }
                }

                Spacer()

                StatusChip(
                    text: PaymentStatus.text(entry.paymentStatusValue),
                    color: PaymentStatus.color(entry.paymentStatusValue)
                )
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.counterparty)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                if let phone = entry.phone, !phone.isEmpty {
                    Text(phone)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 8) {
                PaymentHistoryMetric(title: "Tổng tiền", value: Formatters.money(entry.total), color: AppTheme.primary)
                PaymentHistoryMetric(title: paidTitle, value: Formatters.money(entry.paid), color: AppTheme.success)
                PaymentHistoryMetric(
                    title: "Còn lại",
                    value: Formatters.money(entry.remaining),
                    color: entry.remaining > 0 ? AppTheme.danger : AppTheme.success
                )
            }

            if let notes = entry.notes, !notes.isEmpty {
                Text(notes)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            HStack(spacing: 8) {
                Label(
                    "Cập nhật \(Formatters.dateTime(entry.updatedAt))",
                    systemImage: "clock"
                )
                if let method = entry.method, !method.isEmpty {
                    Text("· \(method)")
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.tertiary)
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .appCard(padding: 14)
    }
}

private struct PaymentHistoryMetric: View {
    let title: String
    let value: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.bold))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}
