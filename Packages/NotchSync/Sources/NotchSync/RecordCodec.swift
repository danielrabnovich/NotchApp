import CloudKit
import Foundation

/// How a Syncable is written to a CloudKit record, and read back.
///
/// Every record lives in one zone of the user's private database and holds the value as JSON in a
/// single encrypted field: CloudKit's encrypted fields are end-to-end encrypted with keys kept in
/// the user's iCloud Keychain, so Apple stores them but can't read them (the same promise as the
/// Mac's DataVault). Only `schema` is in the clear, for telling formats apart later.
public enum RecordCodec {
    public static let zoneName = "NotchApp"
    public static let zoneID = CKRecordZone.ID(zoneName: zoneName, ownerName: CKCurrentUserDefaultName)
    public static let schema: Int64 = 1

    static let payloadKey = "payload"
    static let schemaKey = "schema"

    public enum Failure: Error, Equatable {
        case notOurs(String)
        case noPayload
        case newerSchema(Int64)
    }

    /// "Task.6F1C…": the kind, a dot, and the item's own ID.
    public static func recordID(_ kind: SyncKind, id: String) -> CKRecord.ID {
        CKRecord.ID(recordName: "\(kind.rawValue).\(id)", zoneID: zoneID)
    }

    public static func recordID(for value: some Syncable) -> CKRecord.ID {
        recordID(type(of: value).kind, id: value.syncID)
    }

    /// The kind and ID a record name stands for; nil for records some other build wrote.
    public static func parse(_ id: CKRecord.ID) -> (kind: SyncKind, id: String)? {
        guard let dot = id.recordName.firstIndex(of: "."),
              let kind = SyncKind(rawValue: String(id.recordName[..<dot])) else { return nil }
        let rest = String(id.recordName[id.recordName.index(after: dot)...])
        return rest.isEmpty ? nil : (kind, rest)
    }

    /// Writes the value into `record`: a fresh one, or one rebuilt from saved system fields so the
    /// server sees it as a change to what it already has.
    public static func encode(_ value: some Syncable, into record: CKRecord) throws {
        record.encryptedValues[payloadKey] = try encoder.encode(value)
        record[schemaKey] = schema
    }

    public static func record(for value: some Syncable, systemFields: Data? = nil) throws -> CKRecord {
        let record = systemFields.flatMap(restore) ?? CKRecord(recordType: type(of: value).kind.recordType,
                                                               recordID: recordID(for: value))
        try encode(value, into: record)
        return record
    }

    public static func decode<T: Syncable>(_ type: T.Type, from record: CKRecord) throws -> T {
        if let schema = record[schemaKey] as? Int64, schema > Self.schema { throw Failure.newerSchema(schema) }
        guard let data = record.encryptedValues[payloadKey] as? Data else { throw Failure.noPayload }
        return try decoder.decode(T.self, from: data)
    }

    /// Any of our records, by the kind its name starts with (several kinds share the "Item" type).
    public static func decode(_ record: CKRecord) throws -> any Syncable {
        guard let (kind, _) = parse(record.recordID), kind.recordType == record.recordType else {
            throw Failure.notOurs(record.recordType)
        }
        return try decode(kind.type, from: record)
    }

    // MARK: System fields

    /// What the server needs to recognise the next save as an edit (its change tag), without the
    /// values: kept for each record so edits don't come back as conflicts.
    public static func systemFields(of record: CKRecord) -> Data {
        let coder = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: coder)
        coder.finishEncoding()
        return coder.encodedData
    }

    public static func restore(_ systemFields: Data) -> CKRecord? {
        guard let coder = try? NSKeyedUnarchiver(forReadingFrom: systemFields) else { return nil }
        coder.requiresSecureCoding = true
        defer { coder.finishDecoding() }
        return CKRecord(coder: coder)
    }

    private static let encoder: JSONEncoder = {
        // Dates as Foundation's own number, which JSON carries exactly: a value that comes back
        // even a microsecond off would never equal its own copy, and devices would keep resending it.
        let e = JSONEncoder()
        e.dateEncodingStrategy = .deferredToDate
        e.outputFormatting = .sortedKeys
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .deferredToDate
        return d
    }()
}
