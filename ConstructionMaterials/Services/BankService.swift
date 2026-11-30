import Foundation

enum BankServiceError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}

struct BankService {
    func fetchBanks() async throws -> [Bank] {
        guard let url = URL(string: "https://api.vietqr.io/v2/banks") else {
            throw BankServiceError.message("Địa chỉ danh sách ngân hàng không hợp lệ.")
        }

        let (data, response) = try await URLSession.shared.data(from: url)
        guard let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode) else {
            throw BankServiceError.message("Không tải được danh sách ngân hàng.")
        }

        let decoded = try JSONDecoder().decode(BankListResponse.self, from: data)
        guard decoded.code == "00" else {
            throw BankServiceError.message("Không tải được danh sách ngân hàng.")
        }
        return decoded.data.sorted {
            $0.shortName.localizedCaseInsensitiveCompare($1.shortName) == .orderedAscending
        }
    }
}
