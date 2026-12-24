import SwiftUI
import UIKit

struct FormSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)

            VStack(alignment: .leading, spacing: 12) {
                content
            }
            .padding(14)
            .background(AppTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: AppTheme.cardShadow, radius: 8, x: 0, y: 4)
        }
    }
}

struct FormField: View {
    let title: String
    let placeholder: String
    var icon: String?
    @Binding var text: String
    var keyboard: UIKeyboardType = .default
    var axis: Axis = .horizontal
    var lineLimit: ClosedRange<Int> = 1...1

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let icon {
                    Image(systemName: icon)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(AppTheme.primary)
                        .frame(width: 18)
                }

                TextField(placeholder, text: $text, axis: axis)
                    .font(.subheadline)
                    .keyboardType(keyboard)
                    .textInputAutocapitalization(.words)
                    .lineLimit(lineLimit)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background(AppTheme.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

struct NumericTextField: View {
    @Binding var value: Double
    var placeholder: String = "Nhập số"
    var alignment: TextAlignment = .leading
    var font: Font = .subheadline

    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(placeholder, text: $text)
            .font(font)
            .keyboardType(.decimalPad)
            .multilineTextAlignment(alignment)
            .focused($isFocused)
            .onAppear {
                text = display(value)
            }
            .onChange(of: text) { _, newValue in
                let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    value = 0
                } else if let parsed = parse(newValue) {
                    value = parsed
                }
            }
            .onChange(of: value) { _, newValue in
                let parsed = parse(text)
                if !isFocused || parsed == nil || abs((parsed ?? 0) - newValue) > 0.0001 {
                    text = isFocused ? raw(newValue) : display(newValue)
                }
            }
            .onChange(of: isFocused) { _, focused in
                text = focused ? raw(value) : display(value)
            }
    }

    private func display(_ value: Double) -> String {
        abs(value) < 0.0001 ? "" : Formatters.number(value)
    }

    private func raw(_ value: Double) -> String {
        guard abs(value) >= 0.0001 else { return "" }
        if value.rounded() == value {
            return String(Int(value))
        }
        return String(value).replacingOccurrences(of: ".", with: ",")
    }

    private func parse(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.contains(",") {
            let normalized = trimmed
                .replacingOccurrences(of: ".", with: "")
                .replacingOccurrences(of: ",", with: ".")
            return Double(normalized)
        }

        let dotCount = trimmed.filter { $0 == "." }.count
        if dotCount > 1 {
            return Double(trimmed.replacingOccurrences(of: ".", with: ""))
        }

        if dotCount == 1,
           let dotIndex = trimmed.firstIndex(of: ".") {
            let decimals = trimmed[trimmed.index(after: dotIndex)...]
            if decimals.count == 3, decimals.allSatisfy(\.isNumber) {
                return Double(trimmed.replacingOccurrences(of: ".", with: ""))
            }
        }

        return Double(trimmed)
    }
}

struct FormNumberRow: View {
    let title: String
    @Binding var value: Double
    var suffix: String?
    var width: CGFloat? = nil
    var placeholder: String = "Nhập số"
    var icon: String? = "number"

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                if let icon {
                    Image(systemName: icon)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(AppTheme.primary)
                        .frame(width: 18)
                }

                NumericTextField(value: $value, placeholder: placeholder)

                if let suffix {
                    Text(suffix)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background(AppTheme.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

struct FormPickerRow<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        HStack {
            Text(title)
                .font(.subheadline)
            Spacer()
            content
        }
    }
}

struct FormSelectField: View {
    let title: String
    var icon: String?
    @Binding var selection: String
    let options: [String]
    var placeholder: String = "Chọn..."

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            Menu {
                ForEach(options, id: \.self) { option in
                    Button {
                        selection = option
                    } label: {
                        if selection == option {
                            Label(option, systemImage: "checkmark")
                        } else {
                            Text(option)
                        }
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    if let icon {
                        Image(systemName: icon)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(AppTheme.primary)
                            .frame(width: 18)
                    }

                    Text(selection.isEmpty ? placeholder : selection)
                        .font(.subheadline)
                        .foregroundStyle(selection.isEmpty ? .secondary : .primary)

                    Spacer()

                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .background(AppTheme.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }
}

struct FormTotalRow: View {
    let title: String
    let value: String
    var isTotal: Bool = false
    var color: Color = .primary

    var body: some View {
        HStack {
            Text(title)
                .font(isTotal ? .subheadline.weight(.bold) : .subheadline)
                .foregroundStyle(isTotal ? .primary : .secondary)
            Spacer()
            Text(value)
                .font(isTotal ? .headline.weight(.bold) : .subheadline.weight(.medium))
                .foregroundStyle(color)
        }
    }
}
