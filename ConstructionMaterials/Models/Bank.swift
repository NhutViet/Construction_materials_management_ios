import Foundation

struct Bank: Codable, Identifiable, Hashable {
    let id: Int
    let name: String
    let code: String
    let bin: String
    let shortName: String
    let logo: String
    let transferSupported: Int?
    let lookupSupported: Int?

    var logoURL: URL? {
        URL(string: logo)
    }
}

struct BankListResponse: Codable {
    let code: String
    let desc: String?
    let data: [Bank]
}
