import SwiftUI

struct InventoryView: View {
    @State private var materials: [Material] = []
    @State private var searchText = ""
    @State private var filters: [String: String] = [:]
    @State private var isLoading = true
    @State private var error: String?
    @State private var showCreate = false
    @State private var showFilters = false
    @State private var editingMaterial: Material?

    private let service = MaterialService()

    private var categoryOptions: [AppFilterOption] {
        let categories = Set(
            materials.map {
                $0.category?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            }
        )

        var options = [AppFilterOption(value: "", title: "Tất cả")]
        if categories.contains("") {
            options.append(AppFilterOption(value: "__none__", title: "Chưa phân loại"))
        }
        options.append(
            contentsOf: categories
                .filter { !$0.isEmpty }
                .sorted()
                .map { AppFilterOption(value: $0, title: $0) }
        )
        return options
    }

    private var filterSections: [AppFilterSection] {
        [
            AppFilterSection(
                key: "category",
                title: "Danh mục",
                options: categoryOptions
            ),
            AppFilterSection(
                key: "stock",
                title: "Trạng thái kho",
                options: [
                    AppFilterOption(value: "", title: "Tất cả"),
                    AppFilterOption(value: "in_stock", title: "Còn hàng"),
                    AppFilterOption(value: "low", title: "Sắp hết"),
                    AppFilterOption(value: "out", title: "Hết hàng"),
                    AppFilterOption(value: "inactive", title: "Ngừng hoạt động"),
                ]
            ),
        ]
    }

    private var filteredMaterials: [Material] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let category = filters["category"] ?? ""
        let stock = filters["stock"] ?? ""

        return materials.filter { material in
            let materialCategory = (material.category ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let matchesCategory: Bool
            if category.isEmpty {
                matchesCategory = true
            } else if category == "__none__" {
                matchesCategory = materialCategory.isEmpty
            } else {
                matchesCategory = materialCategory == category
            }

            let matchesStock = stock.isEmpty || stockStatus(for: material) == stock
            let matchesSearch = query.isEmpty
                || material.name.localizedCaseInsensitiveContains(query)
                || (material.category ?? "").localizedCaseInsensitiveContains(query)
                || (material.supplier ?? "").localizedCaseInsensitiveContains(query)
            return matchesCategory && matchesStock && matchesSearch
        }
    }

    private func stockStatus(for material: Material) -> String {
        if material.isInactive { return "inactive" }
        if material.quantityValue <= 0 { return "out" }
        if material.quantityValue <= material.minStockValue { return "low" }
        return "in_stock"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if !materials.isEmpty {
                    AppFilterBar(
                        sections: filterSections,
                        values: $filters,
                        onOpen: { showFilters = true }
                    )
                }

                if let error {
                    ErrorBanner(message: error)
                }

                if isLoading && materials.isEmpty {
                    LoadingStateView(message: "Đang tải hàng hoá...")
                } else if materials.isEmpty {
                    EmptyStateView(
                        icon: "shippingbox",
                        title: "Chưa có vật liệu",
                        message: "Nhấn + để thêm vật tư mới."
                    )
                } else if filteredMaterials.isEmpty {
                    EmptyStateView(
                        icon: "doc.text.magnifyingglass",
                        title: "Không có vật liệu phù hợp",
                        message: "Thử đổi từ khóa tìm kiếm hoặc bộ lọc."
                    )
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(filteredMaterials) { material in
                            Button {
                                editingMaterial = material
                            } label: {
                                MaterialRow(material: material)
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
        .navigationTitle("Hàng hoá")
        .searchable(
            text: $searchText,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "Tìm vật liệu, danh mục, nhà cung cấp"
        )
        .refreshable { await load() }
        .task {
            if materials.isEmpty { await load() }
            #if DEBUG
            let screen = ProcessInfo.processInfo.environment["IOS_TEST_SCREEN"]
            if screen == "materialForm" {
                showCreate = true
            } else if screen == "materialEdit", let first = materials.first {
                editingMaterial = first
            }
            #endif
        }
        .onReceive(NotificationCenter.default.publisher(for: .invoicesDidChange)) { _ in
            Task { await load() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .materialsDidChange)) { _ in
            Task { await load() }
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
            MaterialFormView(material: nil) { saved in
                upsert(saved)
                filters.removeAll()
                searchText = ""
            }
        }
        .sheet(isPresented: $showFilters) {
            AppFilterSheet(
                title: "Lọc hàng hoá",
                sections: filterSections,
                values: $filters
            )
        }
        .sheet(item: $editingMaterial) { material in
            MaterialFormView(material: material) { saved in
                upsert(saved)
            }
        }
    }

    @MainActor
    private func load() async {
        isLoading = true
        error = nil
        do {
            materials = try await service.fetchMaterials()
        } catch {
            if !error.isCancellation {
                self.error = error.userFacingMessage
            }
        }
        isLoading = false
    }

    @MainActor
    private func upsert(_ material: Material) {
        if let index = materials.firstIndex(where: { $0.id == material.id }) {
            materials[index] = material
        } else {
            materials.insert(material, at: 0)
        }
    }
}

private struct MaterialRow: View {
    let material: Material

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(material.name)
                        .font(.subheadline.weight(.semibold))
                    Text(material.category ?? "Chưa phân loại")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if material.isInactive {
                    StatusChip(text: "Ngừng hoạt động", color: AppTheme.muted)
                } else if material.quantityValue <= 0 {
                    StatusChip(text: "Hết hàng", color: AppTheme.danger)
                } else if material.isLowStock {
                    StatusChip(text: "Tồn kho thấp", color: AppTheme.warning)
                }
            }

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Giá bán")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(Formatters.money(material.priceValue))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.primary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Tồn kho")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("\(Formatters.number(material.quantityValue)) \(material.unitValue)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(
                            material.quantityValue <= 0
                                ? AppTheme.danger
                                : (material.isLowStock ? AppTheme.warning : AppTheme.success)
                        )
                }
            }

            if let supplier = material.supplier, !supplier.isEmpty {
                Text("NCC: \(supplier)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .appCard(padding: 14)
    }
}
