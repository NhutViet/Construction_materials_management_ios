import SwiftUI

struct TodayView: View {
    @State private var invoices: [Invoice] = []
    @State private var materials: [Material] = []
    @State private var returnRecords: [ReturnRecord] = []
    @State private var isLoading = true
    @State private var error: String?

    private let invoiceService = InvoiceService()
    private let materialService = MaterialService()
    private let returnService = ReturnService()

    private var calendar: Calendar { Calendar.current }

    private var todayInvoices: [Invoice] {
        invoices
            .filter { !$0.isCancelled }
            .filter { invoice in
                guard let createdAt = Formatters.parseDate(invoice.createdAt) else { return false }
                return calendar.isDateInToday(createdAt)
            }
            .sorted { ($0.createdAt ?? "") > ($1.createdAt ?? "") }
    }

    private var costByMaterial: [String: Double] {
        Dictionary(uniqueKeysWithValues: materials.map { ($0.id, $0.importCost ?? 0) })
    }

    private var todayReturns: [ReturnRecord] {
        returnRecords.filter { record in
            guard let date = Formatters.parseDate(record.returnDate) else { return false }
            return calendar.isDateInToday(date)
        }
    }

    private var soldItems: [TodaySoldItem] {
        var totals: [String: TodaySoldItem] = [:]

        for invoice in todayInvoices {
            let subtotal = invoice.subtotal ?? roundMoney(invoice.items.reduce(0) { $0 + $1.totalPrice })
            let discount = invoice.discountAmount
                ?? roundMoney(subtotal * (invoice.discountRate ?? 0) / 100)
            let netFactor = subtotal > 0 ? max(0, (subtotal - discount) / subtotal) : 1

            for item in invoice.items {
                let key = "\(item.materialId ?? item.materialName)|\(item.unitValue)"
                let cost = roundMoney(item.quantity * (costByMaterial[item.materialId ?? ""] ?? 0))
                let revenue = roundMoney(item.totalPrice * netFactor)

                if var existing = totals[key] {
                    existing.quantity = roundMoney(existing.quantity + item.quantity)
                    existing.revenue = roundMoney(existing.revenue + revenue)
                    existing.cost = roundMoney(existing.cost + cost)
                    totals[key] = existing
                } else {
                    totals[key] = TodaySoldItem(
                        id: key,
                        name: item.materialName,
                        unit: item.unitValue,
                        quantity: item.quantity,
                        revenue: revenue,
                        cost: cost
                    )
                }
            }
        }

        // Trả hàng hôm nay trừ vào doanh thu, số lượng và giá vốn.
        for record in todayReturns {
            for entry in record.items {
                let key = "\(entry.materialId ?? entry.materialName)|\(entry.unit)"
                let revenue = roundMoney(entry.netAmount)
                let cost = roundMoney(entry.costAmount)

                if var existing = totals[key] {
                    existing.quantity = roundMoney(existing.quantity - entry.quantity)
                    existing.revenue = roundMoney(existing.revenue - revenue)
                    existing.cost = roundMoney(existing.cost - cost)
                    totals[key] = existing
                } else {
                    totals[key] = TodaySoldItem(
                        id: key,
                        name: entry.materialName,
                        unit: entry.unit,
                        quantity: -entry.quantity,
                        revenue: -revenue,
                        cost: -cost
                    )
                }
            }
        }

        return totals.values.sorted { $0.revenue > $1.revenue }
    }

    private var totalRevenue: Double {
        roundMoney(soldItems.reduce(0) { $0 + $1.revenue })
    }

    private var totalCost: Double {
        roundMoney(soldItems.reduce(0) { $0 + $1.cost })
    }

    private var grossProfit: Double {
        roundMoney(totalRevenue - totalCost)
    }

    private var margin: Double {
        totalRevenue > 0 ? (grossProfit / totalRevenue) * 100 : 0
    }

    private var totalPaid: Double {
        roundMoney(todayInvoices.reduce(0) { $0 + $1.paidValue })
    }

    private var totalDebt: Double {
        roundMoney(todayInvoices.reduce(0) { $0 + $1.remainingValue })
    }

    private var totalReturned: Double {
        roundMoney(todayReturns.reduce(0) { $0 + $1.totalValue })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let error {
                    ErrorBanner(message: error)
                }

                if isLoading && invoices.isEmpty {
                    LoadingStateView(message: "Đang tổng hợp dữ liệu hôm nay...")
                } else {
                    header

                    LazyVGrid(
                        columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                        spacing: 12
                    ) {
                        SummaryCard(
                            title: "Doanh thu",
                            value: Formatters.money(totalRevenue),
                            subtitle: totalReturned > 0
                                ? "\(todayInvoices.count) hóa đơn · Trả \(Formatters.money(totalReturned))"
                                : "\(todayInvoices.count) hóa đơn",
                            icon: "chart.line.uptrend.xyaxis",
                            color: AppTheme.primary
                        )
                        SummaryCard(
                            title: "Lợi nhuận gộp",
                            value: Formatters.money(grossProfit),
                            subtitle: String(format: "Biên %.1f%% · tạm tính", margin),
                            icon: "chart.pie.fill",
                            color: grossProfit >= 0 ? AppTheme.success : AppTheme.danger
                        )
                        SummaryCard(
                            title: "Đã thu",
                            value: Formatters.money(totalPaid),
                            subtitle: "Còn nợ \(Formatters.money(totalDebt))",
                            icon: "checkmark.circle.fill",
                            color: AppTheme.success
                        )
                        SummaryCard(
                            title: "Giá vốn",
                            value: Formatters.money(totalCost),
                            subtitle: "Theo giá nhập hiện tại",
                            icon: "banknote.fill",
                            color: AppTheme.info
                        )
                    }

                    itemsSection
                }
            }
            .padding(AppTheme.screenPadding)
        }
        .contentMargins(.bottom, 80, for: .scrollContent)
        .background(AppTheme.background.ignoresSafeArea())
        .navigationTitle("Hôm nay")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { if invoices.isEmpty { await load() } }
        .onReceive(NotificationCenter.default.publisher(for: .invoicesDidChange)) { _ in
            Task { await load() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .materialsDidChange)) { _ in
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
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Hôm nay")
                .font(.title2.weight(.bold))
            Text(Formatters.displayDate.string(from: Date()))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text("Số liệu theo hóa đơn tạo trong ngày.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(padding: 16)
    }

    private var itemsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Mặt hàng bán hôm nay")

            if soldItems.isEmpty {
                Text("Hôm nay chưa bán được mặt hàng nào.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .appCard()
            } else {
                ForEach(soldItems) { item in
                    TodaySoldItemCard(item: item)
                }
            }
        }
    }

    @MainActor
    private func load() async {
        isLoading = true
        error = nil
        do {
            async let invoicesTask = invoiceService.fetchInvoices()
            async let materialsTask = materialService.fetchMaterials()
            async let returnsTask = returnService.fetchAllReturnRecords()
            invoices = try await invoicesTask
            materials = (try? await materialsTask) ?? []
            returnRecords = (try? await returnsTask) ?? []
        } catch {
            if !error.isCancellation {
                self.error = error.userFacingMessage
            }
        }
        isLoading = false
    }
}

private struct TodaySoldItem: Identifiable {
    let id: String
    let name: String
    let unit: String
    var quantity: Double
    var revenue: Double
    var cost: Double

    var profit: Double { roundMoney(revenue - cost) }
}

private struct TodaySoldItemCard: View {
    let item: TodaySoldItem

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                Text(item.name)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(Formatters.money(item.revenue))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(AppTheme.primary)
            }

            HStack(spacing: 8) {
                metric(
                    title: "Số lượng",
                    value: "\(Formatters.number(item.quantity)) \(item.unit)",
                    color: AppTheme.info
                )
                metric(
                    title: "Giá vốn",
                    value: Formatters.money(item.cost),
                    color: AppTheme.warning
                )
                metric(
                    title: "Lợi nhuận",
                    value: Formatters.money(item.profit),
                    color: item.profit >= 0 ? AppTheme.success : AppTheme.danger
                )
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
