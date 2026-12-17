import ASCII
import UniqueString

// MARK: - Arrays

extension JSON.Decoder {
    /// Reads an array, handing each index to `body` under the same contract
    /// as `readObject`: returning `false` skips the element.
    public mutating func readArray(
        _ body: (Int, inout JSON.Decoder) throws -> Bool
    ) throws {
        skipWhitespace()
        guard currentByte == .openBracket else {
            throw JSON.DecodeError.unexpectedToken(offset: offset)
        }
        try enterContainer()
        defer { depth &-= 1 }
        offset &+= 1

        skipWhitespace()
        if currentByte == .closeBracket {
            offset &+= 1
            return
        }

        var index = 0
        while true {
            if try !body(index, &self) {
                try skipValue()
            }
            index &+= 1

            skipWhitespace()
            if currentByte == .comma {
                offset &+= 1
                // The element body reads from the cursor as it finds it, so
                // the space after the comma is skipped here rather than by
                // every reader that might be called next.
                skipWhitespace()
                continue
            }
            if currentByte == .closeBracket {
                offset &+= 1
                return
            }
            throw JSON.DecodeError.unexpectedToken(offset: offset)
        }
    }
}

// MARK: - Typed reads

extension JSON.Decoder {
    /// Reads a string, reporting a wrong kind under `key`.
    public mutating func decodeString(forKey key: Span<UInt8>) throws -> UniqueString {
        skipWhitespace()
        guard currentByte == .quote else {
            throw JSON.DecodeError.typeMismatch(key: key.decodedString, offset: offset)
        }
        return try decodeString()
    }

    /// Reads a boolean, reporting a wrong kind under `key`.
    public mutating func decodeBool(forKey key: Span<UInt8>) throws -> Bool {
        skipWhitespace()
        if consumeLiteral(.trueValue) { return true }
        if consumeLiteral(.falseValue) { return false }
        throw JSON.DecodeError.typeMismatch(key: key.decodedString, offset: offset)
    }

    /// Reads an integer, refusing fractions and values that do not fit.
    public mutating func decodeInt(forKey key: Span<UInt8>) throws -> Int {
        try requireNumber(key: key)
        let start = offset
        switch try decodeNumber() {
        case .int(let value):
            return value
        case .uint(let value) where value <= UInt(Int.max):
            return Int(value)
        default:
            offset = start
            throw JSON.DecodeError.typeMismatch(key: key.decodedString, offset: start)
        }
    }

    /// Reads a `UInt`, refusing negatives and overflow.
    public mutating func decodeUInt(forKey key: Span<UInt8>) throws -> UInt {
        try requireNumber(key: key)
        let start = offset
        switch try decodeNumber() {
        case .int(let value) where value >= 0:
            return UInt(value)
        case .uint(let value):
            return value
        default:
            offset = start
            throw JSON.DecodeError.typeMismatch(key: key.decodedString, offset: start)
        }
    }

    /// Reads a `Double`, widening exact integers.
    public mutating func decodeDouble(forKey key: Span<UInt8>) throws -> Double {
        try requireNumber(key: key)
        switch try decodeNumber() {
        case .double(let value): return value
        case .int(let value): return Double(value)
        case .uint(let value): return Double(value)
        }
    }

    /// Reads a nested model.
    public mutating func decode<T: JSON.Decodable & ~Copyable>(
        _ type: T.Type,
        forKey key: Span<UInt8>
    ) throws -> T {
        skipWhitespace()
        guard offset < input.count else {
            throw JSON.DecodeError.typeMismatch(key: key.decodedString, offset: offset)
        }
        return try T.decode(from: &self)
    }

    /// Reads an array of models.
    public mutating func decodeArray<T: JSON.Decodable & ~Copyable>(
        of type: T.Type,
        forKey key: Span<UInt8>
    ) throws -> UniqueArray<T> {
        skipWhitespace()
        guard currentByte == .openBracket else {
            throw JSON.DecodeError.typeMismatch(key: key.decodedString, offset: offset)
        }
        try enterContainer()
        defer { depth &-= 1 }
        // One allocation for the result: the element count is walked out of
        // the masks first, so the buffer never grows and moves its elements.
        let count = try countArrayElements()
        var result = UniqueArray<T>(capacity: count)
        skipWhitespace()
        guard currentByte == .openBracket else {
            throw JSON.DecodeError.unexpectedToken(offset: offset)
        }
        offset &+= 1
        skipWhitespace()
        if currentByte == .closeBracket {
            offset &+= 1
            return result
        }
        while true {
            result.append(try T.decode(from: &self))
            skipWhitespace()
            if currentByte == .comma {
                offset &+= 1
                skipWhitespace()
                continue
            }
            if currentByte == .closeBracket {
                offset &+= 1
                return result
            }
            throw JSON.DecodeError.unexpectedToken(offset: offset)
        }
    }

    /// Counts the elements of the array at the cursor.
    ///
    /// A copy of the cursor walks the values by mask: containers jump to their
    /// closer, so the walk costs per element and per bracket, never per byte
    /// decoded. The caller's cursor does not move.
    mutating func countArrayElements() throws -> Int {
        var walk = self
        walk.skipWhitespace()
        guard walk.currentByte == .openBracket else {
            throw JSON.DecodeError.unexpectedToken(offset: walk.offset)
        }
        walk.offset &+= 1
        walk.skipWhitespace()
        if walk.currentByte == .closeBracket { return 0 }
        var count = 0
        while true {
            try walk.skipValue()
            count &+= 1
            walk.skipWhitespace()
            if walk.currentByte == .comma {
                walk.offset &+= 1
                walk.skipWhitespace()
                continue
            }
            return count
        }
    }

    /// True if the value at the cursor is `null`, consuming it.
    public mutating func decodeIfNull() -> Bool {
        skipWhitespace()
        return consumeLiteral(.nullValue)
    }

    /// Fails when the cursor is not on a number.
    ///
    /// Kept separate so a string under a numeric key reports a type mismatch
    /// while a malformed numeral still reports an invalid number.
    mutating func requireNumber(key: Span<UInt8>) throws {
        skipWhitespace()
        guard offset < input.count,
              input[offset] == .hyphenMinus || isDigit(input[offset])
        else {
            throw JSON.DecodeError.typeMismatch(key: key.decodedString, offset: offset)
        }
    }
}
