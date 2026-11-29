import SwiftUI

struct PaymentHistoryView: View {
    @State private var records: [PaymentRecord] = []
    @State private var searchText = ""
    @State private var filters: [String: String] = [:]
    @State private var isLoading = true
    @State private var error: String?
    @State private var showFilters = false

    private let service = PaymentService()

    private var filterSections: [AppFilterSection] {
        [
            AppFilterSection(
                key: "type",
                title: "Loại phiếu",
                options: [
                    AppFilterOption(value: "", title: "Tất cả"),
                    AppFilterOption(value: PaymentDocumentType.invoice.rawValue, title: "Đơn hàng"),
                    AppFilterOption(value: PaymentDocumentType.stockIn.rawValue, title: "Nhập hàng"),
                ]
            ),
            AppFilterSection(
                key: "method",
                title: "Phương thức",
                options: [
                    AppFilterOption(value: "", title: "Tất cả"),
                    AppFilterOption(value: "cash", title: "Tiền mặt"),
                    AppFilterOption(value: "online", title: "Chuyển khoản"),
                    AppFilterOption(value: "debt", title: "Công nợ"),
                ]
            ),
            AppFilterSection(
                key: "status",
                title: "Sau thanh toán",
                options: AppPaymentFilter.options
            ),
            AppFilterSection(
                key: "date",
                title: "Thời gian thanh toán",
                options: AppFilterDateRange.options
            ),
        ]
    }

    private var filteredRecords: [PaymentRecord] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let type = filters["type"] ?? ""
        let method = filters["method"] ?? ""
        let status = filters["status"] ?? ""
        let dateRange = filters["date"] ?? ""

        return records.filter { record in
            let matchesType = type.isEmpty || record.documentType.rawValue == type
            let matchesMethod = method.isEmpty || (record.method ?? "cash") == method
            let matchesStatus = status.isEmpty || record.paymentStatusValue == status
            let matchesDate = AppFilterDateRange.matches(record.paidAt, value: dateRange)
            let matchesSearch = query.isEmpty
                || record.documentNumber.localizedCaseInsensitiveContains(query)
                || record.counterpartyValue.localizedCaseInsensitiveContains(query)
                || (record.notes ?? "").localizedCaseInsensitiveContains(query)
                || (record.paidByName ?? "").localizedCaseInsensitiveContains(query)
            return matchesType && matchesMethod && matchesStatus && matchesDate && matchesSearch
        }
    }

    private var invoiceReceived: Double {
        filteredRecords
            .filter { $0.documentType == .invoice }
            .reduce(0) { $0 + $1.amount }
    }

    private var stockInPaid: Double {
        filteredRecords
            .filter { $0.documentType == .stockIn }
            .reduce(0) { $0 + $1.amount }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !records.isEmpty {
                    summaryCard
                }

                if !records.isEmpty {
                    AppFilterBar(
                        sections: filterSections,
                        values: $filters,
                        onOpen: { showFilters = true }
                    )
                }

                if let error {
                    ErrorBanner(message: error)
                }

                if isLoading && records.isEmpty {
                    LoadingStateView(message: "Đang tải lịch sử thanh toán...")
                } else if records.isEmpty {
                    EmptyStateView(
                        icon: "creditcard",
                        title: "Chưa có lần thanh toán nào",
                        message: "Mỗi lần thanh toán đơn hàng hoặc phiếu nhập sẽ được lưu tại đây."
                    )
                } else if filteredRecords.isEmpty {
                    EmptyStateView(
                        icon: "doc.text.magnifyingglass",
                        title: "Không có lần thanh toán phù hợp",
                        message: "Thử đổi từ khóa tìm kiếm hoặc bộ lọc."
                    )
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(filteredRecords) { record in
                            NavigationLink {
                                destination(for: record)
                            } label: {
                                PaymentRecordCard(record: record)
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
            prompt: "Tìm mã phiếu, khách hàng, ghi chú"
        )
        .refreshable { await load() }
        .task { if records.isEmpty { await load() } }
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
                title: "Lọc lịch sử thanh toán",
                sections: filterSections,
                values: $filters
            )
        }
    }

    private var summaryCard: some View {
        HStack(spacing: 10) {
            PaymentSummaryMetric(
                title: "Đã thu",
                value: Formatters.money(invoiceReceived),
                icon: "arrow.down.left.circle.fill",
                color: AppTheme.success
            )
            PaymentSummaryMetric(
                title: "Đã trả",
                value: Formatters.money(stockInPaid),
                icon: "arrow.up.right.circle.fill",
                color: AppTheme.warning
            )
        }
        .appCard()
    }

    @ViewBuilder
    private func destination(for record: PaymentRecord) -> some View {
        switch record.documentType {
        case .invoice:
            OrderDetailView(invoiceId: record.documentId)
        case .stockIn:
            StockInDetailView(stockInId: record.documentId)
        }
    }

    @MainActor
    private func load() async {
        isLoading = true
        error = nil
        do {
            records = try await service.fetchPaymentRecords()
        } catch {
            if !error.isCancellation {
                self.error = error.userFacingMessage
            }
        }
        isLoading = false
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

private struct PaymentRecordCard: View {
    let record: PaymentRecord

    private var typeColor: Color {
        record.documentType == .invoice ? AppTheme.primary : AppTheme.info
    }

    private var amountColor: Color {
        record.documentType == .invoice ? AppTheme.success : AppTheme.warning
    }

    private var amountTitle: String {
        record.documentType == .invoice ? "Thu tiền" : "Trả NCC"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                HStack(spacing: 8) {
                    Image(systemName: record.documentType.icon)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(typeColor)
                        .frame(width: 28, height: 28)
                        .background(typeColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                    VStack(alignment: .leading, spacing: 2) {
                        Text(record.documentType.title)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(typeColor)
                        Text(record.documentNumber)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(AppTheme.primary)
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text(amountTitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(Formatters.money(record.amount))
                        .font(.headline.weight(.bold))
                        .foregroundStyle(amountColor)
                }
            }

            Text(record.counterpartyValue)
                .font(.body.weight(.semibold))
                .lineLimit(1)

            HStack(spacing: 8) {
                PaymentHistoryMetric(
                    title: "Tổng đơn",
                    value: Formatters.money(record.totalAmount),
                    color: AppTheme.primary
                )
                PaymentHistoryMetric(
                    title: "Còn lại",
                    value: Formatters.money(record.remainingValue),
                    color: record.remainingValue > 0 ? AppTheme.danger : AppTheme.success
                )
                StatusChip(
                    text: PaymentStatus.text(record.paymentStatusValue),
                    color: PaymentStatus.color(record.paymentStatusValue)
                )
                .frame(maxWidth: .infinity, alignment: .trailing)
            }

            HStack(spacing: 8) {
                Label(
                    Formatters.dateTime(record.paidAt ?? record.createdAt),
                    systemImage: "clock"
                )
                Text("· \(record.methodText)")
                if let name = record.paidByName, !name.isEmpty {
                    Text("· \(name)")
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.tertiary)
            }
            .font(.caption2)
            .foregroundStyle(.secondary)

            if let notes = record.notes, !notes.isEmpty {
                Text(notes)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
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
