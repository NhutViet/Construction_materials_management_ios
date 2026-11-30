import SwiftUI

struct OrderPaymentHistorySheet: View {
    let invoice: Invoice
    let records: [PaymentRecord]

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    FormSection(title: "Tổng quan") {
                        FormTotalRow(
                            title: "Đã thanh toán",
                            value: Formatters.money(invoice.paidValue),
                            color: AppTheme.success
                        )
                        FormTotalRow(
                            title: "Còn lại",
                            value: Formatters.money(invoice.remainingValue),
                            isTotal: true,
                            color: invoice.remainingValue > 0 ? AppTheme.danger : AppTheme.success
                        )
                    }

                    if records.isEmpty {
                        Text(
                            invoice.paidValue > 0
                                ? "Các khoản thanh toán trước đây chưa được ghi lịch sử chi tiết."
                                : "Chưa có lần thanh toán nào."
                        )
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .appCard()
                    } else {
                        VStack(alignment: .leading, spacing: 12) {
                            SectionHeader(title: "Các lần thanh toán (\(records.count))")

                            ForEach(records) { record in
                                OrderPaymentRecordCard(record: record)
                            }
                        }
                    }
                }
                .padding(AppTheme.screenPadding)
            }
            .background(AppTheme.background.ignoresSafeArea())
            .navigationTitle("Lịch sử thanh toán")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") {
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct OrderPaymentRecordCard: View {
    let record: PaymentRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(Formatters.money(record.amount))
                        .font(.headline.weight(.bold))
                        .foregroundStyle(AppTheme.success)
                    Text(Formatters.dateTime(record.paidAt ?? record.createdAt))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                StatusChip(
                    text: PaymentStatus.text(record.paymentStatusValue),
                    color: PaymentStatus.color(record.paymentStatusValue)
                )
            }

            HStack(spacing: 12) {
                Label(record.methodText, systemImage: "creditcard")
                if let name = record.paidByName, !name.isEmpty {
                    Label(name, systemImage: "person")
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Còn lại")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(Formatters.money(record.remainingValue))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(record.remainingValue > 0 ? AppTheme.danger : AppTheme.success)
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)

            if let notes = record.notes, !notes.isEmpty {
                Text("Ghi chú: \(notes)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .appCard(padding: 14)
    }
}
