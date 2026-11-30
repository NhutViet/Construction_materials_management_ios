import Foundation

final class DeliveryReminderRouter: ObservableObject {
    static let shared = DeliveryReminderRouter()

    @Published private(set) var pendingInvoiceId: String?
    @Published private(set) var openCounter = 0

    private init() {}

    func open(invoiceId: String) {
        pendingInvoiceId = invoiceId
        openCounter += 1
    }

    func clear() {
        pendingInvoiceId = nil
    }
}
