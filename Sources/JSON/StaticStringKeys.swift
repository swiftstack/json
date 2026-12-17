import ASCII
import UniqueString

// MARK: - Key convenience

// The key-taking APIs accept spans directly. These overloads exist so a
// literal key at a call site can stay a literal, without making `StaticString`
// part of the key API itself. The conversion is inlined.

extension JSON.Reader {
    @inlinable
    public mutating func requireString(_ key: StaticString) throws -> UniqueString {
        try requireString(
            Span(_unsafeStart: key.utf8Start, count: key.utf8CodeUnitCount))
    }

    @inlinable
    public mutating func requireText(_ key: StaticString) throws -> JSON.Text {
        try requireText(
            Span(_unsafeStart: key.utf8Start, count: key.utf8CodeUnitCount))
    }

    @inlinable
    public mutating func requireBool(_ key: StaticString) throws -> Bool {
        try requireBool(
            Span(_unsafeStart: key.utf8Start, count: key.utf8CodeUnitCount))
    }

    @inlinable
    public mutating func requireInt(_ key: StaticString) throws -> Int {
        try requireInt(
            Span(_unsafeStart: key.utf8Start, count: key.utf8CodeUnitCount))
    }

    @inlinable
    public mutating func requireUInt(_ key: StaticString) throws -> UInt {
        try requireUInt(
            Span(_unsafeStart: key.utf8Start, count: key.utf8CodeUnitCount))
    }

    @inlinable
    public mutating func requireDouble(_ key: StaticString) throws -> Double {
        try requireDouble(
            Span(_unsafeStart: key.utf8Start, count: key.utf8CodeUnitCount))
    }

    @inlinable
    public mutating func require<T: JSON.Decodable & ~Copyable>(
        _ type: T.Type,
        _ key: StaticString
    ) throws -> T {
        try require(
            type,
            Span(_unsafeStart: key.utf8Start, count: key.utf8CodeUnitCount))
    }

    @inlinable
    public mutating func requireArray<T: JSON.Decodable & ~Copyable>(
        of type: T.Type,
        _ key: StaticString
    ) throws -> UniqueArray<T> {
        try requireArray(
            of: type,
            Span(_unsafeStart: key.utf8Start, count: key.utf8CodeUnitCount))
    }

    @inlinable
    public mutating func optionalString(_ key: StaticString) throws -> UniqueString? {
        try optionalString(
            Span(_unsafeStart: key.utf8Start, count: key.utf8CodeUnitCount))
    }

    @inlinable
    public mutating func optionalText(_ key: StaticString) throws -> JSON.Text? {
        try optionalText(
            Span(_unsafeStart: key.utf8Start, count: key.utf8CodeUnitCount))
    }

    @inlinable
    public mutating func optionalBool(_ key: StaticString) throws -> Bool? {
        try optionalBool(
            Span(_unsafeStart: key.utf8Start, count: key.utf8CodeUnitCount))
    }

    @inlinable
    public mutating func optionalInt(_ key: StaticString) throws -> Int? {
        try optionalInt(
            Span(_unsafeStart: key.utf8Start, count: key.utf8CodeUnitCount))
    }

    @inlinable
    public mutating func optionalDouble(_ key: StaticString) throws -> Double? {
        try optionalDouble(
            Span(_unsafeStart: key.utf8Start, count: key.utf8CodeUnitCount))
    }

    @inlinable
    public mutating func optional<T: JSON.Decodable & ~Copyable>(
        _ type: T.Type,
        _ key: StaticString
    ) throws -> T? {
        try optional(
            type,
            Span(_unsafeStart: key.utf8Start, count: key.utf8CodeUnitCount))
    }

    @inlinable
    public mutating func optionalArray<T: JSON.Decodable & ~Copyable>(
        of type: T.Type,
        _ key: StaticString
    ) throws -> UniqueArray<T>? {
        try optionalArray(
            of: type,
            Span(_unsafeStart: key.utf8Start, count: key.utf8CodeUnitCount))
    }

    @inlinable
    public mutating func contains(_ key: StaticString) -> Bool {
        contains(Span(_unsafeStart: key.utf8Start, count: key.utf8CodeUnitCount))
    }
}

extension JSON.Decoder {
    @inlinable
    public mutating func stringEquals(_ expected: StaticString) -> Bool {
        stringEquals(
            Span(_unsafeStart: expected.utf8Start, count: expected.utf8CodeUnitCount))
    }

    @inlinable
    public mutating func decodeString(
        forKey key: StaticString
    ) throws -> UniqueString {
        try decodeString(
            forKey: Span(_unsafeStart: key.utf8Start, count: key.utf8CodeUnitCount))
    }

    @inlinable
    public mutating func decodeBool(forKey key: StaticString) throws -> Bool {
        try decodeBool(
            forKey: Span(_unsafeStart: key.utf8Start, count: key.utf8CodeUnitCount))
    }

    @inlinable
    public mutating func decodeInt(forKey key: StaticString) throws -> Int {
        try decodeInt(
            forKey: Span(_unsafeStart: key.utf8Start, count: key.utf8CodeUnitCount))
    }

    @inlinable
    public mutating func decodeUInt(forKey key: StaticString) throws -> UInt {
        try decodeUInt(
            forKey: Span(_unsafeStart: key.utf8Start, count: key.utf8CodeUnitCount))
    }

    @inlinable
    public mutating func decodeDouble(forKey key: StaticString) throws -> Double {
        try decodeDouble(
            forKey: Span(_unsafeStart: key.utf8Start, count: key.utf8CodeUnitCount))
    }

    @inlinable
    public mutating func decode<T: JSON.Decodable & ~Copyable>(
        _ type: T.Type,
        forKey key: StaticString
    ) throws -> T {
        try decode(
            type,
            forKey: Span(_unsafeStart: key.utf8Start, count: key.utf8CodeUnitCount))
    }

    @inlinable
    public mutating func decodeArray<T: JSON.Decodable & ~Copyable>(
        of type: T.Type,
        forKey key: StaticString
    ) throws -> UniqueArray<T> {
        try decodeArray(
            of: type,
            forKey: Span(_unsafeStart: key.utf8Start, count: key.utf8CodeUnitCount))
    }
}

extension JSON.Encoder {
    @inlinable
    public mutating func encode(key: StaticString) {
        encode(key: Span(_unsafeStart: key.utf8Start, count: key.utf8CodeUnitCount))
    }
}
