import Foundation

// Data this version doesn't know (iOS 1.5.2 41). A project can come from a newer BOMBOCUT on another device, with
// fields this one has never heard of: on the project, a clip, a layer, a word, a style, anywhere. They used to
// disappear the first time this version saved the project. Now every saved thing carries them with it (`Extra`), so
// they survive opening, saving, splitting, copying and undo, and go back into the file next to the known fields.
//
// How: `ProjectCoder` reads and writes with Foundation's JSON coders, but stands between them and our types. A type
// that has `var extra = Extra()` gets every key it doesn't know put in there, and written back beside its own keys.
// Everything else goes straight through, so a file without unknown fields reads and writes exactly like before. The
// plain JSONDecoder / JSONEncoder still work on the same types (they just drop what they don't know).

/// Any JSON value, kept as it was.
enum JSONValue: Codable, Hashable, Sendable {
    case null
    case bool(Bool)
    case int(Int64)
    case uint(UInt64)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if let v = try? c.decode(Double.self) {
            // whole numbers stay whole (a UInt64 seed doesn't fit a Double)
            if v == v.rounded(), let i = try? c.decode(Int64.self) { self = .int(i); return }
            if v > 0, v == v.rounded(), let u = try? c.decode(UInt64.self) { self = .uint(u); return }
            self = .double(v)
        } else if let v = try? c.decode(String.self) {
            self = .string(v)
        } else if let v = try? c.decode(Bool.self) {
            self = .bool(v)
        } else if c.decodeNil() {
            self = .null
        } else if let v = try? c.decode([JSONValue].self) {
            self = .array(v)
        } else {
            self = .object(try c.decode([String: JSONValue].self))
        }
    }

    func encode(to e: Encoder) throws {
        var c = e.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .int(let v): try c.encode(v)
        case .uint(let v): try c.encode(v)
        case .double(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }

    subscript(_ key: String) -> JSONValue? {
        if case .object(let o) = self { return o[key] }
        return nil
    }

    var text: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    var number: Double? {
        switch self {
        case .int(let v): return Double(v)
        case .uint(let v): return Double(v)
        case .double(let v): return v
        default: return nil
        }
    }

    /// Every text in it, at any depth (file names among them).
    func addTexts(to out: inout Set<String>) {
        switch self {
        case .string(let s): out.insert(s)
        case .array(let a): for v in a { v.addTexts(to: &out) }
        case .object(let o): for v in o.values { v.addTexts(to: &out) }
        default: break
        }
    }

    var texts: Set<String> {
        var out = Set<String>()
        addTexts(to: &out)
        return out
    }
}

/// What one saved thing (a clip, a word, a style) had in the file that this version doesn't know. Travels with the
/// value: a copy, the second half of a split and an undo step have it too. Nothing in it: one empty pointer.
struct Extra: Codable, Hashable, Sendable {
    fileprivate var box: Box?

    init() {}

    fileprivate init(keys: [String: JSONValue], unread: [String: Unread], inside: [String: Inside] = [:]) {
        box = keys.isEmpty && unread.isEmpty && inside.isEmpty ? nil : Box(keys: keys, unread: unread, inside: inside)
    }

    /// Unknown fields inside the field `key` whose type can't hold them itself (an enum with values, like an
    /// overlay's kind): `raw` is what the file says, `value` what was read from it.
    mutating func keepInside<T: Encodable>(_ key: String, raw: JSONValue, value: T) {
        guard case .object(let all) = raw, case .object(let known)? = ProjectCoder.tree(value) else { return }
        var i = Inside(beside: all.filter { known[$0.key] == nil }, under: [:])
        for (k, v) in known {
            guard case .object(let was)? = all[k], case .object(let now) = v else { continue }
            let more = was.filter { now[$0.key] == nil }
            if !more.isEmpty { i.under[k] = more }
        }
        guard !i.beside.isEmpty || !i.under.isEmpty else { return }
        var inside = box?.inside ?? [:]
        inside[key] = i
        self = Extra(keys: keys, unread: box?.unread ?? [:], inside: inside)
    }

    /// The field `key` got another content: what was kept for the old one goes.
    mutating func drop(_ key: String) {
        guard let b = box else { return }
        self = Extra(keys: b.keys.filter { $0.key != key }, unread: b.unread, inside: b.inside.filter { $0.key != key })
    }

    fileprivate struct Inside: Hashable, Sendable {
        var beside: [String: JSONValue]            // next to the known case
        var under: [String: [String: JSONValue]]   // in its values (only while it is still that case)

        func added(to v: JSONValue) -> JSONValue {
            guard case .object(var o) = v else { return v }
            for (k, more) in under {
                if case .object(let now)? = o[k] { o[k] = .object(now.merging(more) { a, _ in a }) }
            }
            return .object(o.merging(beside) { a, _ in a })
        }
    }

    var isEmpty: Bool { box == nil }
    /// The unknown fields.
    var keys: [String: JSONValue] { box?.keys ?? [:] }
    /// The fields this version knows, with a value it can't read (they play as their default).
    var unreadKeys: [String] { box.map { Array($0.unread.keys) } ?? [] }

    fileprivate final class Box: Hashable, Sendable {
        let keys: [String: JSONValue]
        let unread: [String: Unread]
        let inside: [String: Inside]
        init(keys: [String: JSONValue], unread: [String: Unread], inside: [String: Inside]) {
            self.keys = keys; self.unread = unread; self.inside = inside
        }
        static func == (a: Box, b: Box) -> Bool { a === b || (a.keys == b.keys && a.unread == b.unread && a.inside == b.inside) }
        func hash(into h: inout Hasher) { h.combine(keys.count); h.combine(unread.count) }
    }

    /// A field this version knows whose value it can't read (a new kind of animation, say). `raw` goes back into the
    /// file as long as nobody changed that field here: `stand` is what it was read as instead, learned right after
    /// the file was read (`ProjectCoder.decode`).
    fileprivate final class Unread: Hashable, @unchecked Sendable {
        let raw: JSONValue
        var stand: JSONValue?
        var learned = false
        init(raw: JSONValue) { self.raw = raw }
        static func == (a: Unread, b: Unread) -> Bool { a === b || a.raw == b.raw }
        func hash(into h: inout Hasher) { h.combine(raw) }
    }

    /// Only the plain coders come here (`ProjectCoder` handles it itself).
    init(from d: Decoder) throws {
        self.init(keys: (try? d.singleValueContainer().decode([String: JSONValue].self)) ?? [:], unread: [:])
    }

    func encode(to e: Encoder) throws {
        var c = e.singleValueContainer()
        try c.encode(keys)
    }

    /// The key it has in every type's CodingKeys (never in a file: `ProjectCoder` spreads it out).
    fileprivate static let key = "extra"
}

// These two are what a type's own (and the compiler's) coding calls for its `extra`: missing is fine, empty is left out.
extension KeyedDecodingContainer {
    func decode(_ type: Extra.Type, forKey key: Key) throws -> Extra {
        try decodeIfPresent(Extra.self, forKey: key) ?? Extra()
    }
}

extension KeyedEncodingContainer {
    mutating func encode(_ value: Extra, forKey key: Key) throws {
        if !value.isEmpty { try encodeIfPresent(value, forKey: key) }
    }
}

/// A key of any name.
struct AnyKey: CodingKey {
    var stringValue: String
    var intValue: Int?
    init(_ s: String) { stringValue = s }
    init(stringValue s: String) { stringValue = s }
    init(intValue i: Int) { stringValue = String(i); intValue = i }
}

/// What came up while a file was read: an item (clip, layer, track...) this version can't read at all. The project
/// then opens to look at only (see ProjectFormat).
final class ReadLog {
    static let key = CodingUserInfoKey(rawValue: "bombocut.readLog")!
    /// Items left out because this version can't read them.
    fileprivate(set) var missed = 0
    /// Fields read as their default because their value makes no sense here.
    fileprivate(set) var unread = 0
    /// Off for a copy to edit here (`decodeCopy`): what can't be read stays out of it.
    fileprivate(set) var keepsUnread = true
    var seals: Bool { keepsUnread }

    static func of(_ d: Decoder) -> ReadLog? { d.userInfo[key] as? ReadLog }

    func miss() { missed += 1 }

    /// Decoded instead of an item that can't be read: steps over it and notes it.
    struct Missed: Decodable {
        init(from d: Decoder) throws { ReadLog.of(d)?.miss() }
    }
}

/// Reads and writes everything that holds a project, or a part of one (projects, iCloud notes, project files,
/// presets), keeping what this version doesn't know.
enum ProjectCoder {
    fileprivate static let learning = CodingUserInfoKey(rawValue: "bombocut.learning")!
    /// Set while a whole file is written: the project then says its format number even when it is 1.
    static let wholeFile = CodingUserInfoKey(rawValue: "bombocut.wholeFile")!

    static func decode<T: Codable>(_ type: T.Type, from data: Data) throws -> T {
        let log = ReadLog()
        let dec = JSONDecoder()
        dec.userInfo[ReadLog.key] = log
        let out = try dec.decode(ReadShell<T>.self, from: data).value
        // a field with a value from the future: remember what it was read as, so it is only replaced when changed
        if log.unread > 0 { _ = try? write(out, learning: true) }
        return out
    }

    /// Read as a copy to edit here: the unknown fields go along, but what this version can't read (an effect, a kind
    /// of layer) stays out, so the copy opens like any project.
    static func decodeCopy<T: Codable>(_ type: T.Type, from data: Data) throws -> T {
        let log = ReadLog()
        log.keepsUnread = false
        let dec = JSONDecoder()
        dec.userInfo[ReadLog.key] = log
        return try dec.decode(ReadShell<T>.self, from: data).value
    }

    static func encode<T: Encodable>(_ value: T) throws -> Data { try write(value, learning: false) }

    private static func write<T: Encodable>(_ value: T, learning l: Bool) throws -> Data {
        let enc = JSONEncoder()
        enc.userInfo[wholeFile] = true
        if l { enc.userInfo[learning] = true }
        return try enc.encode(WriteShell(value: value))
    }

    /// The value as it would be written.
    fileprivate static func tree<T: Encodable>(_ value: T) -> JSONValue? {
        (try? JSONEncoder().encode([WriteShell(value: value)])).flatMap { try? JSONDecoder().decode([JSONValue].self, from: $0) }?.first
    }

    /// A list read item by item: one this version can't read is left out and noted, the others still open. Without a
    /// `ReadLog` (the plain decoder) one unreadable item fails the list, as ever.
    static func items<T: Decodable, K: CodingKey>(_ type: T.Type, _ c: KeyedDecodingContainer<K>, _ key: K, _ log: ReadLog?) throws -> [T]? {
        guard let log else { return try c.decodeIfPresent([T].self, forKey: key) }
        if let all = try? c.decodeIfPresent([T].self, forKey: key) { return all }
        guard c.contains(key), (try? c.decodeNil(forKey: key)) == false else { return nil }
        log.miss()
        guard var list = try? c.nestedUnkeyedContainer(forKey: key) else { return [] }
        var out: [T] = []
        while !list.isAtEnd {
            let at = list.currentIndex
            if let x = try? list.decode(T.self) { out.append(x) } else { _ = try? list.decode(JSONValue.self) }
            if list.currentIndex == at { break }
        }
        return out
    }
}

// MARK: Reading

private struct ReadShell<T: Decodable>: Decodable {
    let value: T
    init(from d: Decoder) throws { value = try T(from: Reader(base: d)) }
}

/// Types Foundation's coders treat specially, and plain lists of numbers and texts: nothing unknown can be in them.
private func isPlain(_ t: Any.Type) -> Bool {
    t == Double.self || t == String.self || t == [Double].self || t == [String].self || t == UUID.self || t == Date.self
        || t == JSONValue.self || t == Data.self || t == URL.self || t == Decimal.self || t == [Int].self || t == [UUID].self
        || t == Extra.self || t == Set<String>.self
}

private struct Reader: Decoder {
    let base: Decoder
    var codingPath: [CodingKey] { base.codingPath }
    var userInfo: [CodingUserInfoKey: Any] { base.userInfo }

    func container<K: CodingKey>(keyedBy type: K.Type) throws -> KeyedDecodingContainer<K> {
        KeyedDecodingContainer(KeyedReader<K>(try base.container(keyedBy: AnyKey.self), ReadLog.of(base)))
    }
    func unkeyedContainer() throws -> UnkeyedDecodingContainer { ListReader(base: try base.unkeyedContainer(), log: ReadLog.of(base)) }
    func singleValueContainer() throws -> SingleValueDecodingContainer { OneReader(base: try base.singleValueContainer()) }
}

private final class KeyedReader<K: CodingKey>: KeyedDecodingContainerProtocol {
    let base: KeyedDecodingContainer<AnyKey>
    let log: ReadLog?
    /// Known fields whose value couldn't be read (the type went on with a default).
    var failed: Set<String> = []

    init(_ base: KeyedDecodingContainer<AnyKey>, _ log: ReadLog?) { self.base = base; self.log = log }

    var codingPath: [CodingKey] { base.codingPath }
    var allKeys: [K] { base.allKeys.compactMap { K(stringValue: $0.stringValue) } }
    func contains(_ key: K) -> Bool { base.contains(AnyKey(key.stringValue)) }
    func decodeNil(forKey key: K) throws -> Bool { try base.decodeNil(forKey: AnyKey(key.stringValue)) }

    @inline(__always) private func noted<V>(_ key: K, _ read: (AnyKey) throws -> V) throws -> V {
        do { return try read(AnyKey(key.stringValue)) } catch {
            if contains(key) { failed.insert(key.stringValue) }
            throw error
        }
    }

    /// Everything here that the type has no key for, and what it has a key for but couldn't read.
    private func extra() throws -> Extra {
        var keys: [String: JSONValue] = [:]
        for k in base.allKeys where k.stringValue == Extra.key || K(stringValue: k.stringValue) == nil {
            keys[k.stringValue] = try base.decode(JSONValue.self, forKey: k)
        }
        var unread: [String: Extra.Unread] = [:]
        for name in failed where log?.keepsUnread != false {
            unread[name] = Extra.Unread(raw: try base.decode(JSONValue.self, forKey: AnyKey(name)))
            log?.unread += 1
        }
        return Extra(keys: keys, unread: unread)
    }

    func decode(_ type: Bool.Type, forKey key: K) throws -> Bool { try noted(key) { try base.decode(type, forKey: $0) } }
    func decode(_ type: String.Type, forKey key: K) throws -> String { try noted(key) { try base.decode(type, forKey: $0) } }
    func decode(_ type: Double.Type, forKey key: K) throws -> Double { try noted(key) { try base.decode(type, forKey: $0) } }
    func decode(_ type: Float.Type, forKey key: K) throws -> Float { try noted(key) { try base.decode(type, forKey: $0) } }
    func decode(_ type: Int.Type, forKey key: K) throws -> Int { try noted(key) { try base.decode(type, forKey: $0) } }
    func decode(_ type: Int8.Type, forKey key: K) throws -> Int8 { try noted(key) { try base.decode(type, forKey: $0) } }
    func decode(_ type: Int16.Type, forKey key: K) throws -> Int16 { try noted(key) { try base.decode(type, forKey: $0) } }
    func decode(_ type: Int32.Type, forKey key: K) throws -> Int32 { try noted(key) { try base.decode(type, forKey: $0) } }
    func decode(_ type: Int64.Type, forKey key: K) throws -> Int64 { try noted(key) { try base.decode(type, forKey: $0) } }
    func decode(_ type: UInt.Type, forKey key: K) throws -> UInt { try noted(key) { try base.decode(type, forKey: $0) } }
    func decode(_ type: UInt8.Type, forKey key: K) throws -> UInt8 { try noted(key) { try base.decode(type, forKey: $0) } }
    func decode(_ type: UInt16.Type, forKey key: K) throws -> UInt16 { try noted(key) { try base.decode(type, forKey: $0) } }
    func decode(_ type: UInt32.Type, forKey key: K) throws -> UInt32 { try noted(key) { try base.decode(type, forKey: $0) } }
    func decode(_ type: UInt64.Type, forKey key: K) throws -> UInt64 { try noted(key) { try base.decode(type, forKey: $0) } }

    func decodeIfPresent(_ type: Bool.Type, forKey key: K) throws -> Bool? { try noted(key) { try base.decodeIfPresent(type, forKey: $0) } }
    func decodeIfPresent(_ type: String.Type, forKey key: K) throws -> String? { try noted(key) { try base.decodeIfPresent(type, forKey: $0) } }
    func decodeIfPresent(_ type: Double.Type, forKey key: K) throws -> Double? { try noted(key) { try base.decodeIfPresent(type, forKey: $0) } }
    func decodeIfPresent(_ type: Int.Type, forKey key: K) throws -> Int? { try noted(key) { try base.decodeIfPresent(type, forKey: $0) } }

    func decode<T: Decodable>(_ type: T.Type, forKey key: K) throws -> T {
        if type == Extra.self { return try extra() as! T }
        if isPlain(type) { return try noted(key) { try base.decode(type, forKey: $0) } }
        return try noted(key) { try base.decode(ReadShell<T>.self, forKey: $0).value }
    }

    func decodeIfPresent<T: Decodable>(_ type: T.Type, forKey key: K) throws -> T? {
        if type == Extra.self { return try extra() as? T }
        if isPlain(type) { return try noted(key) { try base.decodeIfPresent(type, forKey: $0) } }
        return try noted(key) { try base.decodeIfPresent(ReadShell<T>.self, forKey: $0)?.value }
    }

    func nestedContainer<N: CodingKey>(keyedBy type: N.Type, forKey key: K) throws -> KeyedDecodingContainer<N> {
        KeyedDecodingContainer(KeyedReader<N>(try noted(key) { try base.nestedContainer(keyedBy: AnyKey.self, forKey: $0) }, log))
    }
    func nestedUnkeyedContainer(forKey key: K) throws -> UnkeyedDecodingContainer {
        ListReader(base: try noted(key) { try base.nestedUnkeyedContainer(forKey: $0) }, log: log)
    }
    func superDecoder() throws -> Decoder { Reader(base: try base.superDecoder()) }
    func superDecoder(forKey key: K) throws -> Decoder { Reader(base: try base.superDecoder(forKey: AnyKey(key.stringValue))) }
}

private struct ListReader: UnkeyedDecodingContainer {
    var base: UnkeyedDecodingContainer
    let log: ReadLog?
    var codingPath: [CodingKey] { base.codingPath }
    var count: Int? { base.count }
    var isAtEnd: Bool { base.isAtEnd }
    var currentIndex: Int { base.currentIndex }

    mutating func decodeNil() throws -> Bool { try base.decodeNil() }
    mutating func decode(_ type: Bool.Type) throws -> Bool { try base.decode(type) }
    mutating func decode(_ type: String.Type) throws -> String { try base.decode(type) }
    mutating func decode(_ type: Double.Type) throws -> Double { try base.decode(type) }
    mutating func decode(_ type: Float.Type) throws -> Float { try base.decode(type) }
    mutating func decode(_ type: Int.Type) throws -> Int { try base.decode(type) }
    mutating func decode(_ type: Int8.Type) throws -> Int8 { try base.decode(type) }
    mutating func decode(_ type: Int16.Type) throws -> Int16 { try base.decode(type) }
    mutating func decode(_ type: Int32.Type) throws -> Int32 { try base.decode(type) }
    mutating func decode(_ type: Int64.Type) throws -> Int64 { try base.decode(type) }
    mutating func decode(_ type: UInt.Type) throws -> UInt { try base.decode(type) }
    mutating func decode(_ type: UInt8.Type) throws -> UInt8 { try base.decode(type) }
    mutating func decode(_ type: UInt16.Type) throws -> UInt16 { try base.decode(type) }
    mutating func decode(_ type: UInt32.Type) throws -> UInt32 { try base.decode(type) }
    mutating func decode(_ type: UInt64.Type) throws -> UInt64 { try base.decode(type) }

    mutating func decode<T: Decodable>(_ type: T.Type) throws -> T {
        if isPlain(type) { return try base.decode(type) }
        return try base.decode(ReadShell<T>.self).value
    }
    mutating func nestedContainer<N: CodingKey>(keyedBy type: N.Type) throws -> KeyedDecodingContainer<N> {
        KeyedDecodingContainer(KeyedReader<N>(try base.nestedContainer(keyedBy: AnyKey.self), log))
    }
    mutating func nestedUnkeyedContainer() throws -> UnkeyedDecodingContainer { ListReader(base: try base.nestedUnkeyedContainer(), log: log) }
    mutating func superDecoder() throws -> Decoder { Reader(base: try base.superDecoder()) }
}

private struct OneReader: SingleValueDecodingContainer {
    let base: SingleValueDecodingContainer
    var codingPath: [CodingKey] { base.codingPath }
    func decodeNil() -> Bool { base.decodeNil() }
    func decode(_ type: Bool.Type) throws -> Bool { try base.decode(type) }
    func decode(_ type: String.Type) throws -> String { try base.decode(type) }
    func decode(_ type: Double.Type) throws -> Double { try base.decode(type) }
    func decode(_ type: Float.Type) throws -> Float { try base.decode(type) }
    func decode(_ type: Int.Type) throws -> Int { try base.decode(type) }
    func decode(_ type: Int8.Type) throws -> Int8 { try base.decode(type) }
    func decode(_ type: Int16.Type) throws -> Int16 { try base.decode(type) }
    func decode(_ type: Int32.Type) throws -> Int32 { try base.decode(type) }
    func decode(_ type: Int64.Type) throws -> Int64 { try base.decode(type) }
    func decode(_ type: UInt.Type) throws -> UInt { try base.decode(type) }
    func decode(_ type: UInt8.Type) throws -> UInt8 { try base.decode(type) }
    func decode(_ type: UInt16.Type) throws -> UInt16 { try base.decode(type) }
    func decode(_ type: UInt32.Type) throws -> UInt32 { try base.decode(type) }
    func decode(_ type: UInt64.Type) throws -> UInt64 { try base.decode(type) }
    func decode<T: Decodable>(_ type: T.Type) throws -> T {
        if isPlain(type) { return try base.decode(type) }
        return try base.decode(ReadShell<T>.self).value
    }
}

// MARK: Writing

private struct WriteShell<T: Encodable>: Encodable {
    let value: T
    func encode(to e: Encoder) throws { try value.encode(to: Writer(base: e)) }
}

private struct Writer: Encoder {
    let base: Encoder
    var codingPath: [CodingKey] { base.codingPath }
    var userInfo: [CodingUserInfoKey: Any] { base.userInfo }

    func container<K: CodingKey>(keyedBy type: K.Type) -> KeyedEncodingContainer<K> {
        KeyedEncodingContainer(KeyedWriter<K>(base.container(keyedBy: AnyKey.self), learning: base.userInfo[ProjectCoder.learning] != nil))
    }
    func unkeyedContainer() -> UnkeyedEncodingContainer { ListWriter(base: base.unkeyedContainer(), learning: base.userInfo[ProjectCoder.learning] != nil) }
    func singleValueContainer() -> SingleValueEncodingContainer { OneWriter(base: base.singleValueContainer()) }
}

private final class KeyedWriter<K: CodingKey>: KeyedEncodingContainerProtocol {
    var base: KeyedEncodingContainer<AnyKey>
    let learning: Bool
    var unread: [String: Extra.Unread] = [:]
    var inside: [String: Extra.Inside] = [:]

    init(_ base: KeyedEncodingContainer<AnyKey>, learning: Bool) { self.base = base; self.learning = learning }

    var codingPath: [CodingKey] { base.codingPath }

    /// A field that had a value this version can't read: it stays in the file until somebody changes the field here.
    private func keeps<T: Encodable>(_ value: T, _ key: K) -> Bool {
        guard !unread.isEmpty, let u = unread[key.stringValue] else { return false }
        let now = ProjectCoder.tree(value)
        if learning, !u.learned { u.stand = now; u.learned = true }
        return u.learned && u.stand == now
    }

    private func put(_ x: Extra) throws {
        guard let box = x.box else { return }
        for (k, v) in box.keys { try base.encode(v, forKey: AnyKey(k)) }
        for (k, u) in box.unread { try base.encode(u.raw, forKey: AnyKey(k)) }
        unread = box.unread
        inside = box.inside
    }

    func encodeNil(forKey key: K) throws { try base.encodeNil(forKey: AnyKey(key.stringValue)) }
    func encode(_ v: Bool, forKey key: K) throws { if !keeps(v, key) { try base.encode(v, forKey: AnyKey(key.stringValue)) } }
    func encode(_ v: String, forKey key: K) throws { if !keeps(v, key) { try base.encode(v, forKey: AnyKey(key.stringValue)) } }
    func encode(_ v: Double, forKey key: K) throws { if !keeps(v, key) { try base.encode(v, forKey: AnyKey(key.stringValue)) } }
    func encode(_ v: Float, forKey key: K) throws { if !keeps(v, key) { try base.encode(v, forKey: AnyKey(key.stringValue)) } }
    func encode(_ v: Int, forKey key: K) throws { if !keeps(v, key) { try base.encode(v, forKey: AnyKey(key.stringValue)) } }
    func encode(_ v: Int8, forKey key: K) throws { if !keeps(v, key) { try base.encode(v, forKey: AnyKey(key.stringValue)) } }
    func encode(_ v: Int16, forKey key: K) throws { if !keeps(v, key) { try base.encode(v, forKey: AnyKey(key.stringValue)) } }
    func encode(_ v: Int32, forKey key: K) throws { if !keeps(v, key) { try base.encode(v, forKey: AnyKey(key.stringValue)) } }
    func encode(_ v: Int64, forKey key: K) throws { if !keeps(v, key) { try base.encode(v, forKey: AnyKey(key.stringValue)) } }
    func encode(_ v: UInt, forKey key: K) throws { if !keeps(v, key) { try base.encode(v, forKey: AnyKey(key.stringValue)) } }
    func encode(_ v: UInt8, forKey key: K) throws { if !keeps(v, key) { try base.encode(v, forKey: AnyKey(key.stringValue)) } }
    func encode(_ v: UInt16, forKey key: K) throws { if !keeps(v, key) { try base.encode(v, forKey: AnyKey(key.stringValue)) } }
    func encode(_ v: UInt32, forKey key: K) throws { if !keeps(v, key) { try base.encode(v, forKey: AnyKey(key.stringValue)) } }
    func encode(_ v: UInt64, forKey key: K) throws { if !keeps(v, key) { try base.encode(v, forKey: AnyKey(key.stringValue)) } }

    func encode<T: Encodable>(_ v: T, forKey key: K) throws {
        if T.self == Extra.self { return try put(v as! Extra) }
        if keeps(v, key) { return }
        if !inside.isEmpty, let more = inside[key.stringValue], let now = ProjectCoder.tree(v) {
            return try base.encode(more.added(to: now), forKey: AnyKey(key.stringValue))
        }
        if isPlain(T.self) { try base.encode(v, forKey: AnyKey(key.stringValue)) } else {
            try base.encode(WriteShell(value: v), forKey: AnyKey(key.stringValue))
        }
    }

    func nestedContainer<N: CodingKey>(keyedBy type: N.Type, forKey key: K) -> KeyedEncodingContainer<N> {
        KeyedEncodingContainer(KeyedWriter<N>(base.nestedContainer(keyedBy: AnyKey.self, forKey: AnyKey(key.stringValue)), learning: learning))
    }
    func nestedUnkeyedContainer(forKey key: K) -> UnkeyedEncodingContainer {
        ListWriter(base: base.nestedUnkeyedContainer(forKey: AnyKey(key.stringValue)), learning: learning)
    }
    func superEncoder() -> Encoder { Writer(base: base.superEncoder()) }
    func superEncoder(forKey key: K) -> Encoder { Writer(base: base.superEncoder(forKey: AnyKey(key.stringValue))) }
}

private struct ListWriter: UnkeyedEncodingContainer {
    var base: UnkeyedEncodingContainer
    let learning: Bool
    var codingPath: [CodingKey] { base.codingPath }
    var count: Int { base.count }

    mutating func encodeNil() throws { try base.encodeNil() }
    mutating func encode(_ v: Bool) throws { try base.encode(v) }
    mutating func encode(_ v: String) throws { try base.encode(v) }
    mutating func encode(_ v: Double) throws { try base.encode(v) }
    mutating func encode(_ v: Float) throws { try base.encode(v) }
    mutating func encode(_ v: Int) throws { try base.encode(v) }
    mutating func encode(_ v: Int8) throws { try base.encode(v) }
    mutating func encode(_ v: Int16) throws { try base.encode(v) }
    mutating func encode(_ v: Int32) throws { try base.encode(v) }
    mutating func encode(_ v: Int64) throws { try base.encode(v) }
    mutating func encode(_ v: UInt) throws { try base.encode(v) }
    mutating func encode(_ v: UInt8) throws { try base.encode(v) }
    mutating func encode(_ v: UInt16) throws { try base.encode(v) }
    mutating func encode(_ v: UInt32) throws { try base.encode(v) }
    mutating func encode(_ v: UInt64) throws { try base.encode(v) }

    mutating func encode<T: Encodable>(_ v: T) throws {
        if isPlain(T.self) { try base.encode(v) } else { try base.encode(WriteShell(value: v)) }
    }
    mutating func nestedContainer<N: CodingKey>(keyedBy type: N.Type) -> KeyedEncodingContainer<N> {
        KeyedEncodingContainer(KeyedWriter<N>(base.nestedContainer(keyedBy: AnyKey.self), learning: learning))
    }
    mutating func nestedUnkeyedContainer() -> UnkeyedEncodingContainer { ListWriter(base: base.nestedUnkeyedContainer(), learning: learning) }
    mutating func superEncoder() -> Encoder { Writer(base: base.superEncoder()) }
}

private struct OneWriter: SingleValueEncodingContainer {
    var base: SingleValueEncodingContainer
    var codingPath: [CodingKey] { base.codingPath }
    mutating func encodeNil() throws { try base.encodeNil() }
    mutating func encode(_ v: Bool) throws { try base.encode(v) }
    mutating func encode(_ v: String) throws { try base.encode(v) }
    mutating func encode(_ v: Double) throws { try base.encode(v) }
    mutating func encode(_ v: Float) throws { try base.encode(v) }
    mutating func encode(_ v: Int) throws { try base.encode(v) }
    mutating func encode(_ v: Int8) throws { try base.encode(v) }
    mutating func encode(_ v: Int16) throws { try base.encode(v) }
    mutating func encode(_ v: Int32) throws { try base.encode(v) }
    mutating func encode(_ v: Int64) throws { try base.encode(v) }
    mutating func encode(_ v: UInt) throws { try base.encode(v) }
    mutating func encode(_ v: UInt8) throws { try base.encode(v) }
    mutating func encode(_ v: UInt16) throws { try base.encode(v) }
    mutating func encode(_ v: UInt32) throws { try base.encode(v) }
    mutating func encode(_ v: UInt64) throws { try base.encode(v) }
    mutating func encode<T: Encodable>(_ v: T) throws {
        if isPlain(T.self) { try base.encode(v) } else { try base.encode(WriteShell(value: v)) }
    }
}
