import SwiftUI

struct StockInListView: View {
    @State private var stockIns: [StockIn] = []
    @State private var searchText = ""
    @State private var filters: [String: String] = [:]
    @State private var isLoading = true
    @State private var error: String?
    @State private var showCreate = false
    @State private var showFilters = false
    @State private var debugStockInId: String?

    private let service = StockInService()

    private var filterSections: [AppFilterSection] {
        [
            AppFilterSection(
                key: "payment",
                title: "Thanh toán",
                options: AppPaymentFilter.options
            ),
            AppFilterSection(
                key: "date",
                title: "Thời gian nhập",
                options: AppFilterDateRange.options
            ),
        ]
    }

    private var filteredStockIns: [StockIn] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let payment = filters["payment"] ?? ""
        let dateRange = filters["date"] ?? ""

        return stockIns.filter { stockIn in
            let matchesPayment = payment.isEmpty || (stockIn.paymentStatus ?? "unpaid") == payment
            let matchesDate = AppFilterDateRange.matches(
                stockIn.receivedDate ?? stockIn.createdAt,
                value: dateRange
            )
            let matchesSearch = query.isEmpty
                || stockIn.stockInNumber.localizedCaseInsensitiveContains(query)
                || stockIn.supplierValue.localizedCaseInsensitiveContains(query)
                || (stockIn.supplierPhone ?? "").localizedCaseInsensitiveContains(query)
            return matchesPayment && matchesDate && matchesSearch
        }
    }

    private var totalValue: Double {
        filteredStockIns.reduce(0) { $0 + $1.totalValue }
    }

    private var unpaidValue: Double {
        filteredStockIns.reduce(0) { $0 + $1.remainingValue }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !stockIns.isEmpty {
                    HStack(spacing: 12) {
                        SummaryCard(
                            title: "Tổng giá trị nhập",
                            value: Formatters.money(totalValue),
                            subtitle: "\(filteredStockIns.count) phiếu nhập",
                            icon: "tray.and.arrow.down.fill",
                            color: AppTheme.primary
                        )
                        SummaryCard(
                            title: "Còn nợ NCC",
                            value: Formatters.money(unpaidValue),
                            subtitle: "Cần thanh toán",
                            icon: "exclamationmark.circle",
                            color: unpaidValue > 0 ? AppTheme.danger : AppTheme.success
                        )
                    }
                }

                if !stockIns.isEmpty {
                    AppFilterBar(
                        sections: filterSections,
                        values: $filters,
                        onOpen: { showFilters = true }
                    )
                }

                if let error {
                    ErrorBanner(message: error)
                }

                if isLoading && stockIns.isEmpty {
                    LoadingStateView(message: "Đang tải phiếu nhập...")
                } else if stockIns.isEmpty {
                    EmptyStateView(
                        icon: "tray.and.arrow.down",
                        title: "Chưa có phiếu nhập",
                        message: "Nhấn + để tạo phiếu nhập hàng mới."
                    )
                } else if filteredStockIns.isEmpty {
                    EmptyStateView(
                        icon: "doc.text.magnifyingglass",
                        title: "Không có phiếu nhập phù hợp",
                        message: "Thử đổi từ khóa tìm kiếm hoặc bộ lọc."
                    )
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(filteredStockIns) { stockIn in
                            NavigationLink {
                                StockInDetailView(stockInId: stockIn.id)
                            } label: {
                                StockInCard(stockIn: stockIn)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(AppTheme.screenPadding)
        }
        .contentMargins(.bottom, 80, for: .scrollContent)
        .background(AppTheme.background.ignoresSafeArea())
        .navigationTitle("Nhập hàng")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $searchText,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "Tìm mã phiếu, nhà cung cấp, SĐT"
        )
        .refreshable { await load() }
        .task {
            if stockIns.isEmpty { await load() }
            #if DEBUG
            let screen = ProcessInfo.processInfo.environment["IOS_TEST_SCREEN"]
            if screen == "stockInForm" {
                showCreate = true
            } else if (screen == "stockInDetail" || screen == "stockInEdit"), debugStockInId == nil {
                debugStockInId = stockIns.first?.id
            }
            #endif
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showCreate = true
                } label: {
                    Image(systemName: "plus")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await load() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(isLoading)
            }
        }
        .sheet(isPresented: $showCreate) {
            StockInFormView { created in
                stockIns.insert(created, at: 0)
                filters.removeAll()
                searchText = ""
            }
        }
        .sheet(isPresented: $showFilters) {
            AppFilterSheet(
                title: "Lọc phiếu nhập",
                sections: filterSections,
                values: $filters
            )
        }
        .navigationDestination(item: $debugStockInId) { id in
            StockInDetailView(stockInId: id)
        }
        .onReceive(NotificationCenter.default.publisher(for: .stockInsDidChange)) { _ in
            Task { await load() }
        }
    }

    @MainActor
    private func load() async {
        isLoading = true
        error = nil
        do {
            stockIns = try await service.fetchStockIns()
        } catch {
            if !error.isCancellation {
                self.error = error.userFacingMessage
            }
        }
        isLoading = false
    }
}

private struct StockInCard: View {
    let stockIn: StockIn

    private var paymentColor: Color {
        switch stockIn.paymentStatus {
        case "paid": return AppTheme.success
        case "partial": return AppTheme.warning
        default: return AppTheme.danger
        }
    }

    private var paymentText: String {
        switch stockIn.paymentStatus {
        case "paid": return "Đã thanh toán"
        case "partial": return "Thanh toán một phần"
        default: return "Chưa thanh toán"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(stockIn.stockInNumber)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(AppTheme.primary)
                    Text(stockIn.supplierValue)
                        .font(.body.weight(.semibold))
                        .lineLimit(1)
                    Text(Formatters.dateTime(stockIn.createdAt))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 6) {
                    StatusChip(text: paymentText, color: paymentColor)
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.tertiary)
                }
            }

            HStack {
                Label(Formatters.money(stockIn.totalValue), systemImage: "banknote")
                    .font(.caption.weight(.semibold))
                Spacer()
                Text("\(stockIn.itemCount) mặt hàng")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if stockIn.remainingValue > 0 {
                Text("Còn nợ \(Formatters.money(stockIn.remainingValue))")
                    .font(.caption)
                    .foregroundStyle(AppTheme.danger)
            }
        }
        .appCard(padding: 14)
    }
}
