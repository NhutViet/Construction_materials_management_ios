import Foundation
import UserNotifications

final class DeliveryReminderService {
    static let shared = DeliveryReminderService()

    private let center = UNUserNotificationCenter.current()
    private let invoiceService = InvoiceService()
    private let calendar = Calendar.current
    private let identifierPrefix = "delivery-reminder-"

    private init() {}

    func requestAuthorization() async -> Bool {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .denied:
            return false
        case .notDetermined:
            do {
                return try await center.requestAuthorization(options: [.alert, .badge, .sound])
            } catch {
                return false
            }
        @unknown default:
            return false
        }
    }

    func syncReminders() async {
        let settings = await center.notificationSettings()
        guard [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus) else {
            return
        }

        do {
            let invoices = try await invoiceService.fetchInvoices()
            await cancelDeliveryReminders()
            for invoice in invoices {
                await scheduleReminder(for: invoice)
            }
        } catch {
            print("Delivery reminder sync failed: \(error)")
        }
    }

    private func cancelDeliveryReminders() async {
        let requests = await center.pendingNotificationRequests()
        let identifiers = requests
            .map(\.identifier)
            .filter { $0.hasPrefix(identifierPrefix) }
        guard !identifiers.isEmpty else { return }
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    private func scheduleReminder(for invoice: Invoice) async {
        guard !invoice.isCancelled, !invoice.remainingItems.isEmpty else { return }
        guard let deliveryDate = Formatters.parseDate(invoice.deliveryDate) else { return }

        let now = Date()
        let today = calendar.startOfDay(for: now)
        let dueDay = calendar.startOfDay(for: deliveryDate)
        let eightToday = calendar.date(bySettingHour: 8, minute: 0, second: 0, of: today) ?? now
        let remainingQuantity = invoice.remainingItems.reduce(0) { $0 + $1.item.remaining }
        let remainingUnits = Set(invoice.remainingItems.map(\.item.unitValue))
        let remainingText = remainingUnits.count == 1
            ? "Còn \(Formatters.number(remainingQuantity)) \(remainingUnits.first ?? "") chưa giao."
            : "Còn \(invoice.remainingItems.count) mặt hàng chưa giao."

        let content = UNMutableNotificationContent()
        content.sound = .default
        content.userInfo = ["invoiceId": invoice.id]

        let request: UNNotificationRequest

        if dueDay < today || (dueDay == today && now >= eightToday) {
            // Đơn đã quá ngày giao (hoặc đã qua 8:00 của ngày giao): nhắc lại mỗi 8:00 sáng.
            let identifier = "\(identifierPrefix)overdue-\(invoice.id)"
            content.title = "Đơn giao quá hạn"
            content.body = "\(invoice.invoiceNumber) · \(invoice.customerName). \(remainingText)"
            var components = DateComponents()
            components.hour = 8
            components.minute = 0
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
            request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
        } else {
            // Đơn sắp đến ngày giao: nhắc một lần lúc 8:00 sáng ngày giao.
            let identifier = "\(identifierPrefix)due-\(invoice.id)"
            let fireDate = calendar.date(bySettingHour: 8, minute: 0, second: 0, of: dueDay) ?? dueDay
            content.title = "Nhắc giao hàng"
            content.body = "Hôm nay giao \(invoice.invoiceNumber) cho \(invoice.customerName). \(remainingText)"
            let components = calendar.dateComponents(
                [.year, .month, .day, .hour, .minute],
                from: fireDate
            )
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
        }

        do {
            try await center.add(request)
        } catch {
            print("Không thể đặt nhắc giao hàng cho \(invoice.invoiceNumber): \(error)")
        }
    }
}
