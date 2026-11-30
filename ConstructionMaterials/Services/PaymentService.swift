import Foundation
import Supabase

struct PaymentService {
    private var client: SupabaseClient { SupabaseManager.shared.client }

    func fetchPaymentRecords() async throws -> [PaymentRecord] {
        let records: [PaymentRecord] = try await client
            .from("payment_records")
            .select()
            .order("paidAt", ascending: false)
            .limit(1000)
            .execute()
            .value
        return records
    }

    func fetchPaymentRecords(invoiceId: String) async throws -> [PaymentRecord] {
        let records: [PaymentRecord] = try await client
            .from("payment_records")
            .select()
            .eq("invoiceId", value: invoiceId)
            .order("paidAt", ascending: false)
            .execute()
            .value
        return records
    }

    func createPaymentRecord(_ record: PaymentRecordInsert) async throws -> PaymentRecord {
        let created: PaymentRecord = try await client
            .from("payment_records")
            .insert(record)
            .select()
            .single()
            .execute()
            .value
        return created
    }

    func deletePaymentRecord(id: String) async throws {
        _ = try await client
            .from("payment_records")
            .delete()
            .eq("_id", value: id)
            .execute()
    }
}
