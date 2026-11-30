import SwiftUI

struct OrdersView: View {
    @EnvironmentObject private var reminderRouter: DeliveryReminderRouter

    @State private var invoices: [Invoice] = []
    @State private var searchText = ""
    @State private var filters: [String: String] = [:]
    @State private var isLoading = true
    @State private var error: String?
    @State private var showCreate = false
    @State private var showFilters = false
    @State private var debugInvoiceId: String?

    private let service = InvoiceService()

    private var filterSections: [AppFilterSection] {
        [
            AppFilterSection(
                key: "status",
                title: "Trạng thái đơn",
                options: [
                    AppFilterOption(value: "", title: "Tất cả"),
                    AppFilterOption(value: "pending", title: "Chờ xử lý"),
                    AppFilterOption(value: "confirmed", title: "Đang giao"),
                    AppFilterOption(value: "delivered", title: "Đã giao"),
                    AppFilterOption(value: "cancelled", title: "Đã hủy"),
                ]
            ),
            AppFilterSection(
                key: "payment",
                title: "Thanh toán",
                options: AppPaymentFilter.options
            ),
            AppFilterSection(
                key: "date",
                title: "Thời gian tạo",
                options: AppFilterDateRange.options
            ),
        ]
    }

    private var filteredInvoices: [Invoice] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let status = filters["status"] ?? ""
        let payment = filters["payment"] ?? ""
        let dateRange = filters["date"] ?? ""

        return invoices.filter { invoice in
            let matchesStatus = status.isEmpty || invoice.status == status
            let matchesPayment = payment.isEmpty || (invoice.paymentStatus ?? "unpaid") == payment
            let matchesDate = AppFilterDateRange.matches(invoice.createdAt, value: dateRange)
            let matchesSearch = query.isEmpty
                || invoice.invoiceNumber.localizedCaseInsensitiveContains(query)
                || invoice.customerName.localizedCaseInsensitiveContains(query)
                || (invoice.customerPhone ?? "").localizedCaseInsensitiveContains(query)
            return matchesStatus && matchesPayment && matchesDate && matchesSearch
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                AppFilterBar(
                    sections: filterSections,
                    values: $filters,
                    onOpen: { showFilters = true }
                )

                if isLoading && invoices.isEmpty {
                    LoadingStateView(message: "Đang tải hóa đơn...")
                } else {
                    if let error {
                        ErrorBanner(message: error)
                    }

                    if filteredInvoices.isEmpty {
                        EmptyStateView(
                            icon: "doc.text.magnifyingglass",
                            title: "Không có hóa đơn",
                            message: "Thử đổi từ khóa tìm kiếm hoặc bộ lọc."
                        )
                    } else {
                        LazyVStack(spacing: 12) {
                            ForEach(filteredInvoices) { invoice in
                                NavigationLink {
                                    OrderDetailView(invoiceId: invoice.id)
                                } label: {
                                    OrderRow(invoice: invoice)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(AppTheme.screenPadding)
        }
        .contentMargins(.bottom, 80, for: .scrollContent)
        .background(AppTheme.background.ignoresSafeArea())
        .navigationTitle("Đơn hàng")
        .searchable(
            text: $searchText,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "Tìm mã HĐ, khách hàng, SĐT"
        )
        .refreshable { await load() }
        .task {
            if invoices.isEmpty { await load() }
            if let invoiceId = reminderRouter.pendingInvoiceId {
                openReminderInvoice(invoiceId)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .invoicesDidChange)) { _ in
            Task { await load() }
        }
        .onReceive(reminderRouter.$pendingInvoiceId.compactMap { $0 }) { invoiceId in
            openReminderInvoice(invoiceId)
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
            CreateInvoiceView { invoice in
                invoices.insert(invoice, at: 0)
                filters.removeAll()
            }
        }
        .sheet(isPresented: $showFilters) {
            AppFilterSheet(
                title: "Lọc đơn hàng",
                sections: filterSections,
                values: $filters
            )
        }
        .navigationDestination(item: $debugInvoiceId) { id in
            OrderDetailView(invoiceId: id)
        }
        .task {
            #if DEBUG
            let environment = ProcessInfo.processInfo.environment
            if let number = environment["IOS_TEST_INVOICE_NUMBER"],
               let invoice = invoices.first(where: { $0.invoiceNumber == number }) {
                debugInvoiceId = invoice.id
            } else if !invoices.isEmpty, debugInvoiceId == nil,
               let screen = environment["IOS_TEST_SCREEN"],
               ["orderDetail", "editInvoice", "payment", "delivery"].contains(screen) {
                debugInvoiceId = invoices.first?.id
            }
            if environment["IOS_TEST_SCREEN"] == "createInvoice" {
                showCreate = true
            }
            #endif
        }
    }

    @MainActor
    private func openReminderInvoice(_ invoiceId: String) {
        guard !invoiceId.isEmpty else { return }
        if invoices.contains(where: { $0.id == invoiceId }) {
            debugInvoiceId = invoiceId
            reminderRouter.clear()
            return
        }

        Task {
            await load()
            if invoices.contains(where: { $0.id == invoiceId }) {
                debugInvoiceId = invoiceId
            }
            reminderRouter.clear()
        }
    }

    @MainActor
    private func load() async {
        isLoading = true
        error = nil
        do {
            invoices = try await service.fetchInvoices()
        } catch {
            if !error.isCancellation {
                self.error = error.userFacingMessage
            }
        }
        isLoading = false
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        if let number = environment["IOS_TEST_INVOICE_NUMBER"],
           let invoice = invoices.first(where: { $0.invoiceNumber == number }) {
            debugInvoiceId = invoice.id
        } else if let screen = environment["IOS_TEST_SCREEN"] {
            if ["orderDetail", "editInvoice", "payment", "delivery"].contains(screen),
               debugInvoiceId == nil {
                debugInvoiceId = invoices.first?.id
            }
            if screen == "createInvoice" {
                showCreate = true
            }
        }
        #endif
    }
}
