import SwiftUI

struct DeliveryHistoryView: View {
    @State private var records: [DeliveryRecord] = []
    @State private var searchText = ""
    @State private var filters: [String: String] = [:]
    @State private var isLoading = true
    @State private var error: String?
    @State private var showFilters = false

    private let service = InvoiceService()

    private var materialOptions: [AppFilterOption] {
        let names = Set(
            records
                .map(\.materialName)
                .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        )
        return [AppFilterOption(value: "", title: "Tất cả")]
            + names.sorted().map { AppFilterOption(value: $0, title: $0) }
    }

    private var personOptions: [AppFilterOption] {
        let names = Set(
            records
                .compactMap { $0.deliveredByName }
                .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        )
        return [AppFilterOption(value: "", title: "Tất cả")]
            + names.sorted().map { AppFilterOption(value: $0, title: $0) }
    }

    private var filterSections: [AppFilterSection] {
        [
            AppFilterSection(
                key: "date",
                title: "Thời gian giao",
                options: AppFilterDateRange.options
            ),
            AppFilterSection(
                key: "material",
                title: "Vật tư",
                options: materialOptions
            ),
            AppFilterSection(
                key: "person",
                title: "Người giao",
                options: personOptions
            ),
        ]
    }

    private var filteredRecords: [DeliveryRecord] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let dateRange = filters["date"] ?? ""
        let material = filters["material"] ?? ""
        let person = filters["person"] ?? ""

        return records.filter { record in
            let matchesDate = AppFilterDateRange.matches(record.deliveredAt, value: dateRange)
            let matchesMaterial = material.isEmpty || record.materialName == material
            let matchesPerson = person.isEmpty || (record.deliveredByName ?? "") == person
            let matchesSearch = query.isEmpty
                || (record.invoiceNumber ?? "").localizedCaseInsensitiveContains(query)
                || record.materialName.localizedCaseInsensitiveContains(query)
                || (record.deliveredByName ?? "").localizedCaseInsensitiveContains(query)
                || (record.notes ?? "").localizedCaseInsensitiveContains(query)
            return matchesDate && matchesMaterial && matchesPerson && matchesSearch
        }
    }

    private var batches: [DeliveryBatch] {
        DeliveryBatch.group(filteredRecords)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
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
                    LoadingStateView(message: "Đang tải lịch sử giao hàng...")
                } else if records.isEmpty {
                    EmptyStateView(
                        icon: "shippingbox",
                        title: "Chưa có lịch sử",
                        message: "Các đợt giao hàng sẽ xuất hiện tại đây."
                    )
                } else if batches.isEmpty {
                    EmptyStateView(
                        icon: "doc.text.magnifyingglass",
                        title: "Không có lần giao phù hợp",
                        message: "Thử đổi từ khóa tìm kiếm hoặc bộ lọc."
                    )
                } else {
                    ForEach(batches) { batch in
                        DeliveryLogCard(batch: batch)
                    }
                }
            }
            .padding(AppTheme.screenPadding)
        }
        .contentMargins(.bottom, 80, for: .scrollContent)
        .background(AppTheme.background.ignoresSafeArea())
        .navigationTitle("Lịch sử giao hàng")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $searchText,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "Tìm mã hóa đơn, vật tư, người giao"
        )
        .refreshable { await load() }
        .task { if records.isEmpty { await load() } }
        .onReceive(NotificationCenter.default.publisher(for: .invoicesDidChange)) { _ in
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
                title: "Lọc lịch sử giao hàng",
                sections: filterSections,
                values: $filters
            )
        }
    }

    @MainActor
    private func load() async {
        isLoading = true
        error = nil
        do {
            records = try await service.fetchAllDeliveryRecords()
        } catch {
            if !error.isCancellation {
                self.error = error.userFacingMessage
            }
        }
        isLoading = false
    }
}

private struct DeliveryLogCard: View {
    let batch: DeliveryBatch

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(batch.invoiceNumber ?? "—")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(AppTheme.primary)
                    Text(Formatters.dateTime(batch.deliveredAt))
                        .font(.caption)
                        .foregroundStyle(.secondary)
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

            HStack {
                if let name = batch.deliveredByName, !name.isEmpty {
                    Text("Người giao: \(name)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let notes = batch.notes, !notes.isEmpty {
                    Text(notes)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .appCard(padding: 14)
    }
}
