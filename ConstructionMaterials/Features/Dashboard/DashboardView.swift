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

    private var monthlySummaries: [DashboardMonthSummary] {
        // Lấy 13 tháng để tháng đầu tiên trong 12 tháng vẫn có tháng trước để so sánh.
        var raw: [DashboardMonthRaw] = []
        let now = Date()
        for offset in stride(from: 12, through: 0, by: -1) {
            guard let monthDate = calendar.date(byAdding: .month, value: -offset, to: now),
                  let interval = calendar.dateInterval(of: .month, for: monthDate) else {
                continue
            }
            let monthTitle = DashboardDateFormat.monthYear.string(from: monthDate)
            let orders = activeInvoices.filter { isDate($0.createdAt, in: interval) }
            let returns = returnRecords.filter {
                isDate($0.returnDate ?? $0.createdAt, in: interval)
            }
            raw.append(
                DashboardMonthRaw(
                    start: interval.start,
                    shortLabel: DashboardDateFormat.shortMonth.string(from: monthDate),
                    title: "Tháng \(monthTitle)",
                    periodName: "tháng \(monthTitle)",
                    revenue: revenue(in: interval),
                    cost: cost(in: interval),
                    orderCount: orders.count,
                    returnTotal: roundMoney(returns.reduce(0) { $0 + $1.totalValue })
                )
            )
        }

        return Array(raw.suffix(12)).map { item in
            let previous: DashboardMonthRaw? = {
                guard let index = raw.firstIndex(where: { $0.start == item.start }), index > 0 else {
                    return nil
                }
                return raw[index - 1]
            }()
            return DashboardMonthSummary(
                id: item.start,
                shortLabel: item.shortLabel,
                title: item.title,
                periodName: item.periodName,
                revenue: item.revenue,
                cost: item.cost,
                profit: roundMoney(item.revenue - item.cost),
                orderCount: item.orderCount,
                returnTotal: item.returnTotal,
                previousRevenue: previous?.revenue,
                previousPeriodName: previous?.periodName
            )
        }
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
        NavigationLink {
            RevenueMonthlyDetailView(summaries: monthlySummaries)
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Doanh thu 12 tháng gần đây")
                        .font(.headline)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }

                Chart(monthlySummaries) { point in
                    BarMark(
                        x: .value("Tháng", point.id, unit: .month),
                        y: .value("Doanh thu", max(0, point.revenue))
                    )
                    .foregroundStyle(AppTheme.primary.gradient)
                    .cornerRadius(4)
                }
                .frame(height: 180)
                .chartXAxis {
                    AxisMarks(values: monthAxisDates(monthlySummaries)) { value in
                        AxisGridLine()
                        AxisTick()
                        AxisValueLabel {
                            if let date = value.as(Date.self) {
                                Text(DashboardDateFormat.shortMonth.string(from: date))
                                    .font(.caption2)
                            }
                        }
                    }
                }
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

                HStack(spacing: 8) {
                    Text("Đã trừ hàng trả trong từng tháng.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Text("Xem chi tiết")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AppTheme.primary)
                }
            }
            .appCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Xem chi tiết và so sánh doanh thu từng tháng")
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

private enum DashboardDateFormat {
    static let shortMonth: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "vi_VN")
        formatter.dateFormat = "MM/yy"
        return formatter
    }()

    static let monthYear: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "vi_VN")
        formatter.dateFormat = "MM/yyyy"
        return formatter
    }()
}

/// Chọn nhãn trục X cách 2 tháng, bắt đầu từ tháng gần nhất để tháng hiện tại luôn có nhãn.
private func monthAxisDates(_ summaries: [DashboardMonthSummary]) -> [Date] {
    guard !summaries.isEmpty else { return [] }
    let indices = stride(from: summaries.count - 1, through: 0, by: -2).reversed()
    return indices.map { summaries[$0].id }
}

private struct DashboardMonthRaw {
    let start: Date
    let shortLabel: String
    let title: String
    let periodName: String
    let revenue: Double
    let cost: Double
    let orderCount: Int
    let returnTotal: Double
}

private struct DashboardMonthSummary: Identifiable {
    let id: Date
    let shortLabel: String
    let title: String
    let periodName: String
    let revenue: Double
    let cost: Double
    let profit: Double
    let orderCount: Int
    let returnTotal: Double
    let previousRevenue: Double?
    let previousPeriodName: String?
}

private struct RevenueMonthlyDetailView: View {
    let summaries: [DashboardMonthSummary]

    private var totalRevenue: Double {
        roundMoney(summaries.reduce(0) { $0 + $1.revenue })
    }

    private var averageRevenue: Double {
        summaries.isEmpty ? 0 : roundMoney(totalRevenue / Double(summaries.count))
    }

    private var activeMonthCount: Int {
        summaries.filter { $0.revenue > 0.5 }.count
    }

    private var highestMonth: DashboardMonthSummary? {
        summaries.max { $0.revenue < $1.revenue }
    }

    private var lowestMonth: DashboardMonthSummary? {
        summaries.min { $0.revenue < $1.revenue }
    }

    private var orderedSummaries: [DashboardMonthSummary] {
        summaries.sorted { $0.id > $1.id }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                overviewCard
                chartCard

                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(title: "Chi tiết từng tháng")
                    Text("So sánh doanh thu mỗi tháng với tháng liền trước.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    ForEach(orderedSummaries) { summary in
                        DashboardMonthCard(summary: summary)
                    }
                }
            }
            .padding(AppTheme.screenPadding)
        }
        .contentMargins(.bottom, 80, for: .scrollContent)
        .background(AppTheme.background.ignoresSafeArea())
        .navigationTitle("Doanh thu 12 tháng")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var overviewCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Tổng doanh thu 12 tháng")
                .font(.subheadline.weight(.semibold))

            Text(Formatters.money(totalRevenue))
                .font(.title.weight(.bold))
                .foregroundStyle(totalRevenue >= 0 ? AppTheme.primary : AppTheme.danger)
                .lineLimit(1)
                .minimumScaleFactor(0.6)

            if totalRevenue != 0 || activeMonthCount > 0 {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                    spacing: 10
                ) {
                    overviewMetric(
                        title: "Trung bình/tháng",
                        value: Formatters.money(averageRevenue),
                        detail: nil,
                        color: AppTheme.info
                    )
                    overviewMetric(
                        title: "Tháng có doanh thu",
                        value: "\(activeMonthCount)/\(summaries.count)",
                        detail: nil,
                        color: AppTheme.info
                    )
                    if let highestMonth {
                        overviewMetric(
                            title: "Tháng cao nhất",
                            value: highestMonth.shortLabel,
                            detail: Formatters.money(highestMonth.revenue),
                            color: AppTheme.success
                        )
                    }
                    if let lowestMonth {
                        overviewMetric(
                            title: "Tháng thấp nhất",
                            value: lowestMonth.shortLabel,
                            detail: Formatters.money(lowestMonth.revenue),
                            color: AppTheme.warning
                        )
                    }
                }
            } else {
                Text("Chưa phát sinh doanh thu trong 12 tháng gần đây.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard()
    }

    private var chartCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: "Biểu đồ 12 tháng")

            Chart(summaries) { point in
                BarMark(
                    x: .value("Tháng", point.id, unit: .month),
                    y: .value("Doanh thu", max(0, point.revenue))
                )
                .foregroundStyle(AppTheme.primary.gradient)
                .cornerRadius(4)
            }
            .frame(height: 190)
            .chartXAxis {
                AxisMarks(values: monthAxisDates(summaries)) { value in
                    AxisGridLine()
                    AxisTick()
                    AxisValueLabel {
                        if let date = value.as(Date.self) {
                            Text(DashboardDateFormat.shortMonth.string(from: date))
                                .font(.caption2)
                        }
                    }
                }
            }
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

    private func overviewMetric(
        title: String,
        value: String,
        detail: String?,
        color: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(value)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            if let detail {
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            } else {
                Text(" ")
                    .font(.caption2)
                    .hidden()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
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
}

private struct DashboardMonthCard: View {
    let summary: DashboardMonthSummary

    private var hasActivity: Bool {
        abs(summary.revenue) > 0.5
            || abs(summary.cost) > 0.5
            || summary.orderCount > 0
            || summary.returnTotal > 0.5
    }

    private var comparison: (icon: String, text: String, color: Color) {
        guard let previous = summary.previousRevenue,
              let previousPeriod = summary.previousPeriodName else {
            return ("minus", "Chưa có dữ liệu tháng trước để so sánh.", AppTheme.muted)
        }

        let diff = roundMoney(summary.revenue - previous)
        if previous > 0 {
            let percent = diff / previous * 100
            if abs(diff) < 0.5 {
                return ("arrow.right", "Không đổi so với \(previousPeriod)", AppTheme.muted)
            }
            if diff > 0 {
                return (
                    "arrow.up.right",
                    "Tăng \(Formatters.money(diff)) (\(String(format: "%+.1f%%", percent))) so với \(previousPeriod)",
                    AppTheme.success
                )
            }
            return (
                "arrow.down.right",
                "Giảm \(Formatters.money(abs(diff))) (\(String(format: "%.1f%%", percent))) so với \(previousPeriod)",
                AppTheme.danger
            )
        }
        if summary.revenue > 0.5 {
            return (
                "arrow.up.right",
                "Tăng \(Formatters.money(summary.revenue)) so với \(previousPeriod)",
                AppTheme.success
            )
        }
        return ("minus", "Không phát sinh doanh thu", AppTheme.muted)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(summary.title)
                        .font(.headline)
                    Text("\(summary.orderCount) hóa đơn")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(Formatters.money(summary.revenue))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(summary.revenue >= 0 ? AppTheme.primary : AppTheme.danger)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
            }

            let info = comparison
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: info.icon)
                    .font(.caption.weight(.bold))
                    .padding(.top, 1)
                Text(info.text)
                    .font(.caption.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .foregroundStyle(info.color)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(info.color.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            if hasActivity {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                    spacing: 8
                ) {
                    metric(
                        title: "Giá vốn",
                        value: Formatters.money(summary.cost),
                        color: AppTheme.info
                    )
                    metric(
                        title: "Lợi nhuận gộp",
                        value: Formatters.money(summary.profit),
                        color: summary.profit >= 0 ? AppTheme.success : AppTheme.danger
                    )
                    metric(
                        title: "Trả hàng",
                        value: Formatters.money(summary.returnTotal),
                        color: summary.returnTotal > 0 ? AppTheme.warning : AppTheme.muted
                    )
                    metric(
                        title: "Doanh thu/đơn",
                        value: summary.orderCount > 0
                            ? Formatters.money(roundMoney(summary.revenue / Double(summary.orderCount)))
                            : "—",
                        color: AppTheme.primary
                    )
                }
            }
        }
        .appCard(padding: 14)
    }

    private func metric(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.bold))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}
