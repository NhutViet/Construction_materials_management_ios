import SwiftUI

struct AppFilterOption: Identifiable, Hashable {
    let value: String
    let title: String

    var id: String { value }
}

struct AppFilterSection: Identifiable {
    let key: String
    let title: String
    let options: [AppFilterOption]

    var id: String { key }
}

enum AppFilterDateRange {
    static let options: [AppFilterOption] = [
        AppFilterOption(value: "", title: "Tất cả"),
        AppFilterOption(value: "today", title: "Hôm nay"),
        AppFilterOption(value: "7d", title: "7 ngày qua"),
        AppFilterOption(value: "30d", title: "30 ngày qua"),
    ]

    static func matches(_ raw: String?, value: String) -> Bool {
        guard !value.isEmpty else { return true }
        guard let date = Formatters.parseDate(raw) else { return false }

        let calendar = Calendar.current
        switch value {
        case "today":
            return calendar.isDateInToday(date)
        case "7d":
            let start = calendar.date(byAdding: .day, value: -6, to: Date()) ?? Date()
            return date >= calendar.startOfDay(for: start)
        case "30d":
            let start = calendar.date(byAdding: .day, value: -29, to: Date()) ?? Date()
            return date >= calendar.startOfDay(for: start)
        default:
            return true
        }
    }
}

enum AppPaymentFilter {
    static let options: [AppFilterOption] = [
        AppFilterOption(value: "", title: "Tất cả"),
        AppFilterOption(value: "unpaid", title: "Chưa thanh toán"),
        AppFilterOption(value: "partial", title: "Thanh toán một phần"),
        AppFilterOption(value: "paid", title: "Đã thanh toán"),
    ]
}

private struct ActiveAppFilter: Identifiable {
    let id: String
    let title: String
}

struct AppFilterBar: View {
    let sections: [AppFilterSection]
    @Binding var values: [String: String]
    let onOpen: () -> Void

    private var activeFilters: [ActiveAppFilter] {
        sections.compactMap { section in
            let value = values[section.key] ?? ""
            guard !value.isEmpty,
                  let option = section.options.first(where: { $0.value == value }) else {
                return nil
            }
            return ActiveAppFilter(id: section.key, title: option.title)
        }
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button(action: onOpen) {
                    Label(
                        activeFilters.isEmpty ? "Bộ lọc" : "Bộ lọc (\(activeFilters.count))",
                        systemImage: "line.3.horizontal.decrease.circle"
                    )
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .foregroundStyle(activeFilters.isEmpty ? AppTheme.primary : .white)
                    .background(
                        activeFilters.isEmpty ? AppTheme.primary.opacity(0.10) : AppTheme.primary
                    )
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)

                ForEach(activeFilters) { filter in
                    Button {
                        values[filter.id] = ""
                    } label: {
                        HStack(spacing: 5) {
                            Text(filter.title)
                            Image(systemName: "xmark")
                                .font(.caption2.weight(.bold))
                        }
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .foregroundStyle(AppTheme.primary)
                        .background(AppTheme.primary.opacity(0.10))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                if !activeFilters.isEmpty {
                    Button("Xoá") {
                        values.removeAll()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.danger)
                    .padding(.horizontal, 6)
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
    }
}

struct AppFilterSheet: View {
    let title: String
    let sections: [AppFilterSection]
    @Binding var values: [String: String]

    @Environment(\.dismiss) private var dismiss

    private var activeCount: Int {
        sections.reduce(0) { result, section in
            let value = values[section.key] ?? ""
            return result + (value.isEmpty ? 0 : 1)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(sections) { section in
                    Section(section.title) {
                        ForEach(section.options) { option in
                            Button {
                                values[section.key] = option.value
                            } label: {
                                HStack {
                                    Text(option.title)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    if (values[section.key] ?? "") == option.value {
                                        Image(systemName: "checkmark")
                                            .font(.footnote.weight(.bold))
                                            .foregroundStyle(AppTheme.primary)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Xoá") {
                        values.removeAll()
                    }
                    .disabled(activeCount == 0)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Xong") {
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
