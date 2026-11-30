import SwiftUI

struct ProfileEditView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var auth: AuthStore

    @State private var fullname: String
    @State private var phoneNumber: String
    @State private var bankName: String
    @State private var bankNumber: String
    @State private var banks: [Bank] = []
    @State private var selectedBank: Bank?
    @State private var showBankPicker = false
    @State private var bankSearch = ""
    @State private var isLoadingBanks = false
    @State private var banksError: String?
    @State private var isSaving = false
    @State private var error: String?

    private let bankService = BankService()

    init(profile: Profile) {
        _fullname = State(initialValue: profile.fullname ?? "")
        _phoneNumber = State(initialValue: profile.phoneNumber ?? "")
        _bankName = State(initialValue: profile.bankName ?? "")
        _bankNumber = State(initialValue: profile.bankNumber ?? "")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    FormSection(title: "Tài khoản") {
                        FormTotalRow(title: "Tên đăng nhập", value: auth.profile?.username ?? "—")
                        FormTotalRow(title: "Email", value: auth.profile?.email ?? "—")
                    }

                    FormSection(title: "Thông tin cá nhân") {
                        FormField(
                            title: "Họ và tên",
                            placeholder: "Nguyễn Văn A",
                            icon: "person.fill",
                            text: $fullname
                        )
                        FormField(
                            title: "Số điện thoại",
                            placeholder: "09xx xxx xxx",
                            icon: "phone.fill",
                            text: $phoneNumber,
                            keyboard: .phonePad
                        )
                    }

                    FormSection(title: "Thông tin thanh toán") {
                        Button {
                            showBankPicker = true
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "building.columns.fill")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(AppTheme.primary)
                                    .frame(width: 22)

                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Ngân hàng")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Text(bankName.isEmpty ? "Chọn ngân hàng" : bankName)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(bankName.isEmpty ? .secondary : .primary)
                                        .multilineTextAlignment(.leading)
                                }

                                Spacer()

                                if isLoadingBanks {
                                    ProgressView()
                                        .controlSize(.small)
                                } else {
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(
                                AppTheme.background,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)

                        FormField(
                            title: "Số tài khoản",
                            placeholder: "Số tài khoản nhận tiền",
                            icon: "creditcard.fill",
                            text: $bankNumber,
                            keyboard: .numberPad
                        )
                    }

                    if let error {
                        ErrorBanner(message: error)
                    }
                }
                .padding(AppTheme.screenPadding)
            }
            .background(AppTheme.background.ignoresSafeArea())
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Sửa hồ sơ")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                FormActionBar(
                    isSaving: isSaving,
                    onCancel: { dismiss() },
                    onSave: save
                )
            }
            .interactiveDismissDisabled(isSaving)
            .task {
                await loadBanks()
                #if DEBUG
                if ProcessInfo.processInfo.environment["IOS_TEST_BANK_PICKER"] == "1" {
                    showBankPicker = true
                }
                #endif
            }
            .sheet(isPresented: $showBankPicker) {
                bankPicker
            }
        }
        .presentationDetents([.large])
    }

    private var filteredBanks: [Bank] {
        let query = bankSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return banks }
        return banks.filter { bank in
            bank.name.localizedCaseInsensitiveContains(query)
                || bank.shortName.localizedCaseInsensitiveContains(query)
                || bank.code.localizedCaseInsensitiveContains(query)
                || bank.bin.localizedCaseInsensitiveContains(query)
        }
    }

    private var bankPicker: some View {
        NavigationStack {
            Group {
                if isLoadingBanks && banks.isEmpty {
                    LoadingStateView(message: "Đang tải danh sách ngân hàng...")
                } else if let banksError, banks.isEmpty {
                    VStack(spacing: 14) {
                        ErrorBanner(message: banksError)
                        Button("Thử lại") {
                            Task { await loadBanks(force: true) }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(AppTheme.primary)
                    }
                    .padding(AppTheme.screenPadding)
                } else if filteredBanks.isEmpty {
                    EmptyStateView(
                        icon: "building.columns",
                        title: "Không tìm thấy ngân hàng",
                        message: "Thử tên khác, mã ngân hàng hoặc BIN."
                    )
                } else {
                    List(filteredBanks) { bank in
                        Button {
                            selectBank(bank)
                        } label: {
                            bankRow(bank)
                        }
                        .buttonStyle(.plain)
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Chọn ngân hàng")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(
                text: $bankSearch,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Tìm tên, mã ngân hàng, BIN"
            )
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") {
                        showBankPicker = false
                    }
                }
            }
        }
        .presentationDetents([.large])
    }

    private func bankRow(_ bank: Bank) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: bank.logoURL) { phase in
                if let image = phase.image {
                    image
                        .resizable()
                        .scaledToFit()
                } else {
                    Image(systemName: "building.columns.fill")
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 38, height: 38)
            .background(AppTheme.background, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(bank.name)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                Text("\(bank.code) · \(bank.shortName) · BIN \(bank.bin)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if selectedBank?.id == bank.id {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(AppTheme.primary)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private func selectBank(_ bank: Bank) {
        selectedBank = bank
        bankName = bank.name
        bankSearch = ""
        showBankPicker = false
    }

    @MainActor
    private func loadBanks(force: Bool = false) async {
        if !force, !banks.isEmpty { return }
        isLoadingBanks = true
        banksError = nil
        do {
            banks = try await bankService.fetchBanks()
            if selectedBank == nil, !bankName.isEmpty {
                selectedBank = banks.first { bank in
                    bank.name.caseInsensitiveCompare(bankName) == .orderedSame
                        || bank.shortName.caseInsensitiveCompare(bankName) == .orderedSame
                        || bank.code.caseInsensitiveCompare(bankName) == .orderedSame
                } ?? banks.first { bank in
                    bank.name.localizedCaseInsensitiveContains(bankName)
                        || bank.shortName.localizedCaseInsensitiveContains(bankName)
                }
            }
        } catch {
            if !error.isCancellation {
                banksError = error.userFacingMessage
            }
        }
        isLoadingBanks = false
    }

    private func save() {
        guard !fullname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            error = "Vui lòng nhập họ và tên."
            return
        }
        error = nil
        isSaving = true
        Task {
            await auth.updateProfile(
                fullname: fullname,
                phoneNumber: phoneNumber,
                bankName: bankName,
                bankNumber: bankNumber
            )
            if let authError = auth.error {
                self.error = authError
                isSaving = false
            } else {
                dismiss()
            }
        }
    }
}
