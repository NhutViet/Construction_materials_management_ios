import SwiftUI
import Charts

struct DashboardView: View {
    @EnvironmentObject private var auth: AuthStore

    @State private var invoices: [Invoice] = []
    @State private var materials: [Material] = []
    @State private var stockIns: [StockIn] = []
    @State private var returnRecords: [ReturnRecord] = []
    @State private var isLoading = true
    @State private var error: String?

    @State private var showCreateInvoice = false
    @State private var showCreateStockIn = false
    @State private var editingMaterial: Material?

    private let invoiceService = InvoiceService()
    private let materialService = MaterialService()
    private let stockInService = StockInService()
    private let returnService = ReturnService()

    private var calendar: Calendar { Calendar.current }

    private var activeInvoices: [Invoice] {
        invoices.filter { !$0.isCancelled }
    }

    private var recentInvoices: [Invoice] {
        activeInvoices.sorted { ($0.createdAt ?? "") > ($1.createdAt ?? "") }
    }

    private var costByMaterial: [String: Double] {
        Dictionary(uniqueKeysWithValues: materials.map { ($0.id, $0.importCost ?? 0) })
    }

    // MARK: - Thời gian

    private var currentMonthInterval: DateInterval? {
        calendar.dateInterval(of: .month, for: Date())
    }

    private var previousMonthInterval: DateInterval? {
        guard let current = currentMonthInterval,
              let previousMonth = calendar.date(byAdding: .month, value: -1, to: current.start) else {
            return nil
        }
        return calendar.dateInterval(of: .month, for: previousMonth)
    }

    private func isDate(_ raw: String?, in interval: DateInterval) -> Bool {
        guard let value = Formatters.parseDate(raw) else { return false }
        return value >= interval.start && value < interval.end
    }

    private func revenue(in interval: DateInterval) -> Double {
        let sales = activeInvoices.reduce(0.0) { sum, invoice in
            isDate(invoice.createdAt, in: interval) ? sum + invoice.totalValue : sum
        }
        let returns = returnRecords.reduce(0.0) { sum, record in
            isDate(record.returnDate ?? record.createdAt, in: interval)
                ? sum + record.totalValue
                : sum
        }
        return roundMoney(sales - returns)
    }

    private func cost(in interval: DateInterval) -> Double {
        let salesCost = activeInvoices.reduce(0.0) { total, invoice in
            guard isDate(invoice.createdAt, in: interval) else { return total }
            return total + invoice.items.reduce(0.0) { sum, item in
                sum + item.quantity * (costByMaterial[item.materialId ?? ""] ?? 0)
            }
        }
        let returnsCost = returnRecords.reduce(0.0) { total, record in
            guard isDate(record.returnDate ?? record.createdAt, in: interval) else { return total }
            let value = record.costAmount ?? record.items.reduce(0) { $0 + $1.costAmount }
            return total + value
        }
        return roundMoney(salesCost - returnsCost)
    }

    // MARK: - Chỉ số tháng này

    private var monthInvoices: [Invoice] {
        guard let interval = currentMonthInterval else { return [] }
        return activeInvoices.filter { isDate($0.createdAt, in: interval) }
    }

    private var monthRevenue: Double {
        guard let interval = currentMonthInterval else { return 0 }
        return revenue(in: interval)
    }

    private var previousMonthRevenue: Double {
        guard let interval = previousMonthInterval else { return 0 }
        return revenue(in: interval)
    }

    private var monthCost: Double {
        guard let interval = currentMonthInterval else { return 0 }
        return cost(in: interval)
    }

    private var monthProfit: Double {
        roundMoney(monthRevenue - monthCost)
    }

    private var monthProfitMargin: Double {
        monthRevenue > 0 ? (monthProfit / monthRevenue) * 100 : 0
    }

    private var revenueSubtitle: String {
        let orderText = "\(monthInvoices.count) đơn"
        guard previousMonthRevenue > 0 else {
            return monthInvoices.isEmpty ? "Chưa có doanh thu" : orderText
        }
        let rate = (monthRevenue - previousMonthRevenue) / previousMonthRevenue * 100
        return String(format: "%@ · %@%.1f%%", orderText, rate >= 0 ? "↑" : "↓", abs(rate))
    }

    private var profitSubtitle: String {
        monthRevenue > 0 ? String(format: "Biên %.1f%% · tạm tính", monthProfitMargin) : "Chưa có doanh thu"
    }

    // MARK: - Công nợ & tồn kho

    private var customerSummaries: [CustomerSummary] {
        CustomerSummary.from(invoices: activeInvoices)
    }

    private var debtorCustomers: [CustomerSummary] {
        customerSummaries
            .filter { $0.remaining > 0.5 }
            .sorted { $0.remaining > $1.remaining }
    }

    private var totalDebt: Double {
        roundMoney(activeInvoices.reduce(0) { $0 + $1.remainingValue })
    }

    private var supplierPayable: Double {
        roundMoney(stockIns.reduce(0) { $0 + $1.remainingValue })
    }

    private var unpaidStockInCount: Int {
        stockIns.filter { $0.remainingValue > 0.5 }.count
    }

    private var inventoryValue: Double {
        roundMoney(materials.reduce(0) { $0 + $1.quantityValue * ($1.importCost ?? 0) })
    }

    private var lowStockMaterials: [Material] {
        materials
            .filter { $0.isAvailable && $0.isLowStock }
            .sorted { lhs, rhs in
                let lhsRatio = lhs.minStockValue > 0 ? lhs.quantityValue / lhs.minStockValue : lhs.quantityValue
                let rhsRatio = rhs.minStockValue > 0 ? rhs.quantityValue / rhs.minStockValue : rhs.quantityValue
                if lhsRatio != rhsRatio { return lhsRatio < rhsRatio }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
    }

    // MARK: - Đơn cần giao

    private var pendingDeliveries: [Invoice] {
        activeInvoices
            .filter { !$0.remainingItems.isEmpty }
            .sorted { lhs, rhs in
                let leftDate = Formatters.parseDate(lhs.deliveryDate) ?? .distantFuture
                let rightDate = Formatters.parseDate(rhs.deliveryDate) ?? .distantFuture
                if leftDate != rightDate { return leftDate < rightDate }
                return (lhs.createdAt ?? "") > (rhs.createdAt ?? "")
            }
    }

    private func deliveryDue(for invoice: Invoice) -> (text: String, color: Color) {
        guard let date = Formatters.parseDate(invoice.deliveryDate) else {
            return ("Chưa hẹn ngày giao", AppTheme.muted)
        }
        let today = calendar.startOfDay(for: Date())
        if calendar.isDateInToday(date) {
            return ("Giao hôm nay", AppTheme.warning)
        }
        if date < today {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: today).day ?? 1
            return (days <= 1 ? "Quá hạn 1 ngày" : "Quá hạn \(days) ngày", AppTheme.danger)
        }
        if calendar.isDateInTomorrow(date) {
            return ("Giao ngày mai", AppTheme.info)
        }
        return ("Giao \(Formatters.date(invoice.deliveryDate))", AppTheme.info)
    }

    // MARK: - Doanh số vật liệu tháng này

    private var monthReturns: [ReturnRecord] {
        guard let interval = currentMonthInterval else { return [] }
        return returnRecords.filter { isDate($0.returnDate ?? $0.createdAt, in: interval) }
    }

    private var monthMaterialSales: [DashboardMaterialSale] {
        guard let interval = currentMonthInterval else { return [] }
        var totals: [String: DashboardMaterialSale] = [:]

        for invoice in activeInvoices where isDate(invoice.createdAt, in: interval) {
            let subtotal = invoice.subtotal ?? roundMoney(invoice.items.reduce(0) { $0 + $1.totalPrice })
            let discount = invoice.discountAmount
                ?? roundMoney(subtotal * (invoice.discountRate ?? 0) / 100)
            let netFactor = subtotal > 0 ? max(0, (subtotal - discount) / subtotal) : 1

            for item in invoice.items {
                let key = "\(item.materialId ?? item.materialName)|\(item.unitValue)"
                let revenue = roundMoney(item.totalPrice * netFactor)
                if var existing = totals[key] {
                    existing.quantity = roundMoney(existing.quantity + item.quantity)
                    existing.revenue = roundMoney(existing.revenue + revenue)
                    totals[key] = existing
                } else {
                    totals[key] = DashboardMaterialSale(
                        id: key,
                        name: item.materialName,
                        unit: item.unitValue,
                        quantity: item.quantity,
                        revenue: revenue
                    )
                }
            }
        }

        // Trả hàng trong tháng trừ vào số lượng và doanh thu vật liệu.
        for record in monthReturns {
            for entry in record.items {
                let key = "\(entry.materialId ?? entry.materialName)|\(entry.unit)"
                let revenue = roundMoney(entry.netAmount)
                if var existing = totals[key] {
                    existing.quantity = roundMoney(existing.quantity - entry.quantity)
                    existing.revenue = roundMoney(existing.revenue - revenue)
                    totals[key] = existing
                } else {
                    totals[key] = DashboardMaterialSale(
                        id: key,
                        name: entry.materialName,
                        unit: entry.unit,
                        quantity: -entry.quantity,
                        revenue: -revenue
                    )
                }
            }
        }

        return totals.values
            .filter { $0.revenue > 0 || $0.quantity > 0 }
            .sorted { $0.revenue > $1.revenue }
    }

    private var topMaterials: [DashboardMaterialSale] {
        Array(monthMaterialSales.prefix(5))
    }

    private var topMaterialMaxRevenue: Double {
        topMaterials.map(\.revenue).max() ?? 0
    }

    private var monthlyRevenue: [DashboardMonthPoint] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "vi_VN")
        formatter.dateFormat = "MM/yy"

        var points: [DashboardMonthPoint] = []
        let now = Date()
        for offset in stride(from: 5, through: 0, by: -1) {
            guard let monthDate = calendar.date(byAdding: .month, value: -offset, to: now),
                  let interval = calendar.dateInterval(of: .month, for: monthDate) else {
                continue
            }
            points.append(
                DashboardMonthPoint(
                    id: interval.start,
                    label: formatter.string(from: monthDate),
                    revenue: revenue(in: interval)
                )
            )
        }
        return points
    }

    // MARK: - Body

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                greeting

                if let error {
                    ErrorBanner(message: error)
                }

                if isLoading && invoices.isEmpty {
                    LoadingStateView(message: "Đang tải tổng quan...")
                } else {
                    metricsGrid

                    if !pendingDeliveries.isEmpty {
                        pendingDeliverySection
                    }

                    if !lowStockMaterials.isEmpty {
                        lowStockSection
                    }

                    revenueChartCard
                    topMaterialsCard

                    if !debtorCustomers.isEmpty {
                        debtorsSection
                    }

                    recentOrdersSection
                }
            }
            .padding(AppTheme.screenPadding)
        }
        .contentMargins(.bottom, 80, for: .scrollContent)
        .background(AppTheme.background.ignoresSafeArea())
        .navigationTitle("Tổng quan")
        .refreshable { await load() }
        .task { if invoices.isEmpty { await load() } }
        .onReceive(NotificationCenter.default.publisher(for: .invoicesDidChange)) { _ in
            Task { await load() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .materialsDidChange)) { _ in
            Task { await load() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .stockInsDidChange)) { _ in
            Task { await load() }
        }
        .sheet(isPresented: $showCreateInvoice) {
            CreateInvoiceView { _ in }
        }
        .sheet(isPresented: $showCreateStockIn) {
            StockInFormView { _ in }
        }
        .sheet(item: $editingMaterial) { material in
            MaterialFormView(material: material) { _ in }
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
    }

    // MARK: - Header

    private var greeting: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Xin chào,")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(auth.profile?.displayName ?? "Quản lý")
                        .font(.title2.weight(.bold))
                    Text(Formatters.displayDate.string(from: Date()))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "shippingbox.fill")
                    .font(.title2)
                    .foregroundStyle(AppTheme.primary)
                    .frame(width: 46, height: 46)
                    .background(AppTheme.primary.opacity(0.12), in: Circle())
            }

            HStack(spacing: 10) {
                Button {
                    showCreateInvoice = true
                } label: {
                    Label("Tạo hóa đơn", systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .foregroundStyle(.white)
                        .background(AppTheme.primary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                Button {
                    showCreateStockIn = true
                } label: {
                    Label("Nhập hàng", systemImage: "tray.and.arrow.down.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .foregroundStyle(AppTheme.primary)
                        .background(AppTheme.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(padding: 16)
    }

    // MARK: - Chỉ số

    private var metricsGrid: some View {
        LazyVGrid(
            columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
            spacing: 12
        ) {
            SummaryCard(
                title: "Doanh thu tháng này",
                value: Formatters.money(monthRevenue),
                subtitle: revenueSubtitle,
                icon: "chart.line.uptrend.xyaxis",
                color: AppTheme.primary
            )
            SummaryCard(
                title: "Lợi nhuận gộp",
                value: Formatters.money(monthProfit),
                subtitle: profitSubtitle,
                icon: "chart.pie.fill",
                color: monthProfit >= 0 ? AppTheme.success : AppTheme.danger
            )
            SummaryCard(
                title: "Cần thu",
                value: Formatters.money(totalDebt),
                subtitle: debtorCustomers.isEmpty ? "Không có công nợ" : "\(debtorCustomers.count) khách còn nợ",
                icon: "exclamationmark.circle",
                color: totalDebt > 0.5 ? AppTheme.danger : AppTheme.success
            )
            SummaryCard(
                title: "Cần trả NCC",
                value: Formatters.money(supplierPayable),
                subtitle: supplierPayable > 0.5 ? "\(unpaidStockInCount) phiếu còn nợ" : "Đã trả đủ NCC",
                icon: "tray.and.arrow.down.fill",
                color: supplierPayable > 0.5 ? AppTheme.danger : AppTheme.success
            )
            SummaryCard(
                title: "Giá trị tồn kho",
                value: Formatters.money(inventoryValue),
                subtitle: "\(materials.count) mặt hàng",
                icon: "shippingbox.fill",
                color: AppTheme.info
            )
            SummaryCard(
                title: "Tồn kho thấp",
                value: "\(lowStockMaterials.count)",
                subtitle: lowStockMaterials.isEmpty ? "Đã đủ hàng" : "mặt hàng cần nhập",
                icon: "exclamationmark.triangle.fill",
                color: lowStockMaterials.isEmpty ? AppTheme.success : AppTheme.warning
            )
        }
    }

    // MARK: - Đơn cần giao

    private var pendingDeliverySection: some View {
        let shown = Array(pendingDeliveries.prefix(3))

        return VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Đơn cần giao (\(pendingDeliveries.count))")

            VStack(spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, invoice in
                    let due = deliveryDue(for: invoice)
                    NavigationLink {
                        OrderDetailView(invoiceId: invoice.id)
                    } label: {
                        pendingDeliveryRow(invoice: invoice, due: due)
                    }
                    .buttonStyle(.plain)

                    if index < shown.count - 1 {
                        Divider().padding(.vertical, 10)
                    }
                }
            }
            .appCard(padding: 14)

            if pendingDeliveries.count > shown.count {
                Text("Còn \(pendingDeliveries.count - shown.count) đơn khác trong tab Đơn hàng.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func pendingDeliveryRow(invoice: Invoice, due: (text: String, color: Color)) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(invoice.invoiceNumber)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(AppTheme.primary)
                    Text(invoice.customerName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                }
                Spacer()
                StatusChip(text: due.text, color: due.color)
            }

            HStack {
                Label(
                    "Còn \(invoice.remainingItems.count) mặt hàng chưa giao",
                    systemImage: "shippingbox"
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .contentShape(Rectangle())
    }

    // MARK: - Hàng sắp hết

    private var lowStockSection: some View {
        let shown = Array(lowStockMaterials.prefix(4))

        return VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Hàng sắp hết (\(lowStockMaterials.count))")

            VStack(spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, material in
                    Button {
                        editingMaterial = material
                    } label: {
                        lowStockRow(material)
                    }
                    .buttonStyle(.plain)

                    if index < shown.count - 1 {
                        Divider().padding(.vertical, 10)
                    }
                }
            }
            .appCard(padding: 14)

            if lowStockMaterials.count > shown.count {
                Text("Còn \(lowStockMaterials.count - shown.count) mặt hàng khác trong tab Hàng hoá.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func lowStockRow(_ material: Material) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(material.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text("Tồn \(Formatters.number(material.quantityValue)) \(material.unitValue) · Tối thiểu \(Formatters.number(material.minStockValue)) \(material.unitValue)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            StatusChip(
                text: material.quantityValue <= 0 ? "Hết hàng" : "Sắp hết",
                color: material.quantityValue <= 0 ? AppTheme.danger : AppTheme.warning
            )
            Image(systemName: "chevron.right")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }

    // MARK: - Biểu đồ

    private var revenueChartCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: "Doanh thu 6 tháng gần đây")

            Chart(monthlyRevenue) { point in
                BarMark(
                    x: .value("Tháng", point.label),
                    y: .value("Doanh thu", max(0, point.revenue))
                )
                .foregroundStyle(AppTheme.primary.gradient)
                .cornerRadius(6)
            }
            .frame(height: 180)
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let amount = value.as(Double.self) {
                            Text(shortMoney(amount))
                                .font(.caption2)
                        }
                    }
                }
            }

            Text("Doanh thu đã trừ hàng trả trong từng tháng.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .appCard()
    }

    // MARK: - Top vật liệu

    private var topMaterialsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: "Top vật liệu bán chạy tháng này")

            if topMaterials.isEmpty {
                Text("Chưa có doanh số trong tháng này.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(topMaterials.enumerated()), id: \.element.id) { index, item in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Text("\(index + 1)")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(AppTheme.primary)
                                    .frame(width: 22, height: 22)
                                    .background(AppTheme.primary.opacity(0.12), in: Circle())

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                        .font(.footnote.weight(.semibold))
                                        .lineLimit(1)
                                    Text("Đã bán \(Formatters.number(item.quantity)) \(item.unit)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }

                                Spacer()

                                Text(Formatters.money(item.revenue))
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(AppTheme.primary)
                            }

                            GeometryReader { geometry in
                                let ratio = topMaterialMaxRevenue > 0
                                    ? max(0, item.revenue / topMaterialMaxRevenue)
                                    : 0
                                Capsule()
                                    .fill(AppTheme.primary.opacity(0.15))
                                    .overlay(alignment: .leading) {
                                        Capsule()
                                            .fill(AppTheme.primary)
                                            .frame(width: max(6, geometry.size.width * ratio))
                                    }
                            }
                            .frame(height: 6)
                            .padding(.leading, 30)
                        }
                    }
                }
            }
        }
        .appCard()
    }

    // MARK: - Khách còn nợ

    private var debtorsSection: some View {
        let shown = Array(debtorCustomers.prefix(4))

        return VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Khách hàng còn nợ")

            VStack(spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, customer in
                    NavigationLink {
                        CustomerDetailView(customerKey: customer.id)
                    } label: {
                        debtorRow(customer)
                    }
                    .buttonStyle(.plain)

                    if index < shown.count - 1 {
                        Divider().padding(.vertical, 10)
                    }
                }
            }
            .appCard(padding: 14)

            if debtorCustomers.count > shown.count {
                Text("Còn \(debtorCustomers.count - shown.count) khách khác trong menu Khách hàng.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func debtorRow(_ customer: CustomerSummary) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(customer.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(customer.phone.isEmpty ? "\(customer.invoiceCount) hóa đơn" : customer.phone)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(Formatters.money(customer.remaining))
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(AppTheme.danger)
                Text("Còn nợ")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }

    // MARK: - Đơn gần đây

    private var recentOrdersSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Đơn hàng gần đây")

            let recent = Array(recentInvoices.prefix(5))
            if recent.isEmpty {
                EmptyStateView(
                    icon: "doc.text.magnifyingglass",
                    title: "Chưa có đơn hàng",
                    message: "Các hóa đơn mới sẽ xuất hiện tại đây."
                )
            } else {
                VStack(spacing: 12) {
                    ForEach(recent) { invoice in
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

    private func shortMoney(_ value: Double) -> String {
        if value >= 1_000_000_000 {
            return String(format: "%.1ftỷ", value / 1_000_000_000)
        }
        if value >= 1_000_000 {
            return String(format: "%.0ftr", value / 1_000_000)
        }
        if value >= 1_000 {
            return String(format: "%.0fk", value / 1_000)
        }
        return "\(Int(value))"
    }

    @MainActor
    private func load() async {
        isLoading = true
        error = nil
        do {
            async let fetchedInvoices = invoiceService.fetchInvoices()
            async let fetchedMaterials = materialService.fetchMaterials()
            async let fetchedStockIns = stockInService.fetchStockIns()
            async let fetchedReturns = returnService.fetchAllReturnRecords()

            invoices = try await fetchedInvoices
            materials = (try? await fetchedMaterials) ?? []
            stockIns = (try? await fetchedStockIns) ?? []
            returnRecords = (try? await fetchedReturns) ?? []
        } catch {
            if !error.isCancellation {
                self.error = error.userFacingMessage
            }
        }
        isLoading = false
    }
}

private struct DashboardMaterialSale: Identifiable {
    let id: String
    let name: String
    let unit: String
    var quantity: Double
    var revenue: Double
}

private struct DashboardMonthPoint: Identifiable {
    let id: Date
    let label: String
    let revenue: Double
}
