import ASCII
import UniqueString

// MARK: - Reader

extension JSON {
    /// A keyed view of one object, in the style of `KeyedDecodingContainer`.
    ///
    /// The reader walks the object forwards from where the last request
    /// stopped, and remembers nothing else. A model that asks for its keys in
    /// document order therefore never revisits a byte, and one that asks out
    /// of order restarts the walk from the beginning of the object.
    ///
    /// That is the opposite of a skip list, and it is what simdjson's
    /// `find_field_unordered` does: keep one cursor, scan onwards, and when
    /// the end is reached without a match, scan the missed prefix again.
    /// Nothing is stored, so a model with a hundred fields costs no more than
    /// one with three.
    public struct Reader: ~Copyable, ~Escapable {
        /// The decoder state for this object, copied when the object opens.
        ///
        /// Walking mutates only this copy. The parent's cursor is reached
        /// through the two refs below, and only `endObject` writes it back.
        var decoder: JSON.Decoder
        /// The parent decoder's cursor, borrowed for the walk.
        var offsetRef: MutableRef<Int>
        /// The parent decoder's depth, restored by `endObject`.
        var depthRef: MutableRef<Int32>
        /// Offset of the object's `{`.
        let start: Int
        /// Offset just past the object's `}`, once the walk finished.
        var end: Int
        /// Where the walk resumes.
        var cursor: Int
        /// True once the walk has reached `}`.
        var finished = false
        /// Depth before this object was entered, restored by `endObject`.
        let outerDepth: Int32

        @_lifetime(copy decoder, copy offsetRef, copy depthRef)
        init(
            decoder: consuming JSON.Decoder,
            offsetRef: consuming MutableRef<Int>,
            depthRef: consuming MutableRef<Int32>,
            start: Int,
            outerDepth: Int32
        ) {
            self.decoder = decoder
            self.offsetRef = consume offsetRef
            self.depthRef = consume depthRef
            self.start = start
            self.outerDepth = outerDepth
            self.end = start
            self.cursor = start &+ 1
        }

        /// True when the string starting at `offset` equals `expected`,
        /// comparing the bytes in place.
        func name(at offset: Int, equals expected: Span<UInt8>) -> Bool {
            var decoder = JSON.Decoder(
                input: self.decoder.input, index: self.decoder.index,
                limits: self.decoder.limits,
                offset: offset,
                depth: self.decoder.depth)
            return decoder.stringEquals(expected)
        }
    }
}

// MARK: - Walking

extension JSON.Reader {
    /// Finds where `key`'s value starts, or `nil` when the object has no such
    /// key.
    ///
    /// The walk goes forwards from where the last request left it; if the end
    /// of the object comes first, it starts over from the beginning and stops
    /// where it began. That is exactly simdjson's `find_field_unordered`: no
    /// bookkeeping at all, at the cost of re-reading the prefix and skipping
    /// the values it already passed.
    ///
    /// The restart is free in the common case, because the skipped prefix
    /// only re-scans keys and jumps over values by mask, without decoding
    /// either.
    mutating func locate(_ key: Span<UInt8>) -> Int? {
        // Forwards from the cursor. `break` here exits the loop, not the
        // switch: a plain `break` inside `switch` only leaves the `switch`,
        // and that turned a missing key into an endless walk.
        forward: while !finished {
            switch try? step(wanted: key) {
            case let .key(valueStart, matched)?:
                if matched {
                    return valueStart
                }
            case .end?, nil:
                break forward
            }
        }

        // Missed: scan the prefix the cursor had already passed.
        var decoder = JSON.Decoder(
            input: self.decoder.input, index: self.decoder.index,
            limits: self.decoder.limits,
            offset: start &+ 1, depth: self.decoder.depth)
        decoder.skipWhitespace()
        while decoder.offset < cursor {
            guard decoder.currentByte == .quote else { break }
            // `stringEquals` scans the key once and leaves the cursor past it,
            // so no separate skip is needed here either.
            let matched = decoder.stringEquals(key)
            decoder.skipWhitespace()
            guard decoder.currentByte == .colon else { break }
            decoder.offset &+= 1
            decoder.skipWhitespace()
            let valueStart = decoder.offset
            if matched {
                return valueStart
            }
            try? decoder.skipValue()
            decoder.skipWhitespace()
            if decoder.currentByte == .comma {
                decoder.offset &+= 1
                decoder.skipWhitespace()
            }
        }
        return nil
    }

    /// What one step produced.
    enum Step {
        /// A key that is not the one asked for, with the walk past its value.
        case key(valueStart: Int, matched: Bool)
        /// The object ended.
        case end
    }

    /// Moves the walk past the value that was just read.
    ///
    /// Called by the typed readers with the offset they finished at, so the
    /// value is consumed once by the reader and never skipped separately.
    mutating func resume(after offset: Int) {
        // The walk only ever moves forwards. A value read at an offset behind
        // the cursor was already stepped over, so resuming there would re-walk
        // keys that were already passed.
        if offset > cursor {
            cursor = offset
        }
    }

    /// Reads one key and steps over its value.
    ///
    /// The walk only ever needs the key's bytes long enough to compare them,
    /// so no name is ever copied: the caller either takes the value or moves on.
    private mutating func step(wanted key: Span<UInt8>) throws -> Step {
        self.decoder.offset = cursor
        self.decoder.skipWhitespace()

        if self.decoder.currentByte == .closeBrace {
            end = self.decoder.offset &+ 1
            finished = true
            return .end
        }
        if self.decoder.currentByte == .comma {
            self.decoder.offset &+= 1
            self.decoder.skipWhitespace()
        }
        guard self.decoder.currentByte == .quote else {
            throw JSON.DecodeError.unexpectedToken(
                offset: self.decoder.offset)
        }
        // `stringEquals` finds the closing quote and leaves the cursor past
        // it, so the key is scanned once whether or not it matches.
        let matched = self.decoder.stringEquals(key)
        self.decoder.skipWhitespace()
        guard self.decoder.currentByte == .colon else {
            throw JSON.DecodeError.unexpectedToken(
                offset: self.decoder.offset)
        }
        self.decoder.offset &+= 1
        self.decoder.skipWhitespace()

        let valueStart = self.decoder.offset
        if matched {
            // Leave the value in place: the caller reads it once and the walk
            // resumes past it, so its bytes are touched only once.
            cursor = valueStart
        } else {
            try self.decoder.skipValue()
            cursor = self.decoder.offset
        }
        return .key(valueStart: valueStart, matched: matched)
    }
}

// MARK: - Typed reads

extension JSON.Reader {
    /// A decoder on `key`'s value, failing when the key is absent.
    @_lifetime(&self)
    mutating func required(_ key: Span<UInt8>) throws -> JSON.Decoder {
        guard let offset = locate(key) else {
            throw JSON.DecodeError.missingKey(key.decodedString, offset: end)
        }
        return JSON.Decoder(
            input: self.decoder.input, index: self.decoder.index,
            limits: self.decoder.limits,
            offset: offset, depth: self.decoder.depth)
    }

    /// A decoder on `key`'s value, or `nil` when the key is absent.
    @_lifetime(&self)
    mutating func present(_ key: Span<UInt8>) -> JSON.Decoder? {
        guard let offset = locate(key) else { return nil }
        return JSON.Decoder(
            input: self.decoder.input, index: self.decoder.index,
            limits: self.decoder.limits,
            offset: offset, depth: self.decoder.depth)
    }

    /// Reads a string as decoded text, failing when absent or of the wrong
    /// kind.
    ///
    /// No `String` is built: a model that only stores or compares the text
    /// keeps the `UniqueString`. `String` is available through the generic
    /// `require(String.self, _:)`.
    public mutating func requireString(_ key: Span<UInt8>) throws -> UniqueString {
        var decoder = try required(key)
        let value = try decoder.decodeString(forKey: key)
        resume(after: decoder.offset)
        return value
    }

    /// Reads a string as `JSON.Text`, failing when absent or of the wrong
    /// kind.
    ///
    /// Unescaped values borrow the document instead of copying it.
    public mutating func requireText(_ key: Span<UInt8>) throws -> JSON.Text {
        var decoder = try required(key)
        let value = try decoder.decodeText()
        resume(after: decoder.offset)
        return value
    }

    /// Reads a boolean.
    public mutating func requireBool(_ key: Span<UInt8>) throws -> Bool {
        var decoder = try required(key)
        let value = try decoder.decodeBool(forKey: key)
        resume(after: decoder.offset)
        return value
    }

    /// Reads an integer.
    public mutating func requireInt(_ key: Span<UInt8>) throws -> Int {
        var decoder = try required(key)
        let value = try decoder.decodeInt(forKey: key)
        resume(after: decoder.offset)
        return value
    }

    /// Reads a `UInt`.
    public mutating func requireUInt(_ key: Span<UInt8>) throws -> UInt {
        var decoder = try required(key)
        let value = try decoder.decodeUInt(forKey: key)
        resume(after: decoder.offset)
        return value
    }

    /// Reads a `Double`.
    public mutating func requireDouble(_ key: Span<UInt8>) throws -> Double {
        var decoder = try required(key)
        let value = try decoder.decodeDouble(forKey: key)
        resume(after: decoder.offset)
        return value
    }

    /// Reads a nested model.
    public mutating func require<T: JSON.Decodable & ~Copyable>(
        _ type: T.Type,
        _ key: Span<UInt8>
    ) throws -> T {
        var decoder = try required(key)
        let value = try T.decode(from: &decoder)
        resume(after: decoder.offset)
        return value
    }

    /// Reads an array of models.
    public mutating func requireArray<T: JSON.Decodable & ~Copyable>(
        of type: T.Type,
        _ key: Span<UInt8>
    ) throws -> UniqueArray<T> {
        var decoder = try required(key)
        let value = try decoder.decodeArray(of: type, forKey: key)
        resume(after: decoder.offset)
        return value
    }

    /// Reads an optional string; absence and `null` both give `nil`.
    public mutating func optionalString(_ key: Span<UInt8>) throws -> UniqueString? {
        guard var decoder = present(key) else { return nil }
        if decoder.decodeIfNull() {
            resume(after: decoder.offset)
            return nil
        }
        let value = try decoder.decodeString(forKey: key)
        resume(after: decoder.offset)
        return value
    }

    /// Reads an optional `JSON.Text`; absence and `null` both give `nil`.
    public mutating func optionalText(_ key: Span<UInt8>) throws -> JSON.Text? {
        guard var decoder = present(key) else { return nil }
        if decoder.decodeIfNull() {
            resume(after: decoder.offset)
            return nil
        }
        let value = try decoder.decodeText()
        resume(after: decoder.offset)
        return value
    }

    /// Reads an optional boolean.
    public mutating func optionalBool(_ key: Span<UInt8>) throws -> Bool? {
        guard var decoder = present(key) else { return nil }
        if decoder.decodeIfNull() {
            resume(after: decoder.offset)
            return nil
        }
        let value = try decoder.decodeBool(forKey: key)
        resume(after: decoder.offset)
        return value
    }

    /// Reads an optional integer.
    public mutating func optionalInt(_ key: Span<UInt8>) throws -> Int? {
        guard var decoder = present(key) else { return nil }
        if decoder.decodeIfNull() {
            resume(after: decoder.offset)
            return nil
        }
        let value = try decoder.decodeInt(forKey: key)
        resume(after: decoder.offset)
        return value
    }

    /// Reads an optional `Double`.
    public mutating func optionalDouble(_ key: Span<UInt8>) throws -> Double? {
        guard var decoder = present(key) else { return nil }
        if decoder.decodeIfNull() {
            resume(after: decoder.offset)
            return nil
        }
        let value = try decoder.decodeDouble(forKey: key)
        resume(after: decoder.offset)
        return value
    }

    /// Reads an optional nested model.
    public mutating func optional<T: JSON.Decodable & ~Copyable>(
        _ type: T.Type,
        _ key: Span<UInt8>
    ) throws -> T? {
        guard var decoder = present(key) else { return nil }
        if decoder.decodeIfNull() {
            resume(after: decoder.offset)
            return nil
        }
        let value = try T.decode(from: &decoder)
        resume(after: decoder.offset)
        return value
    }

    /// Reads an optional array of models.
    public mutating func optionalArray<T: JSON.Decodable & ~Copyable>(
        of type: T.Type,
        _ key: Span<UInt8>
    ) throws -> UniqueArray<T>? {
        guard var decoder = present(key) else { return nil }
        if decoder.decodeIfNull() {
            resume(after: decoder.offset)
            return nil
        }
        let value = try decoder.decodeArray(of: type, forKey: key)
        resume(after: decoder.offset)
        return value
    }

    /// True when the document holds `key`.
    public mutating func contains(_ key: Span<UInt8>) -> Bool {
        locate(key) != nil
    }
}

// MARK: - Entry point

extension JSON.Decoder {
    /// Hands the object at the cursor to `body` as a reader.
    ///
    /// The body runs exactly once. The reader walks lazily as the body asks
    /// for keys, and is stepped through to its end afterwards so the cursor
    /// ends up past the object.
    ///
    /// Named apart from `object(_:)` because the two readers differ: this one
    /// stores only the keys it stepped over, the other stores every key.
    /// Hands the object to `body` and returns whatever it builds.
    @discardableResult
    public mutating func object<T>(
        _ body: (inout JSON.Reader) throws -> T
    ) throws -> T {
        var reader = try beginObject()
        let value = try body(&reader)
        reader.endObject()
        return value
    }

    /// Opens the object at the cursor and hands back its reader.
    ///
    /// The reader borrows the decoder until `endObject()` is called on it, so
    /// the decoder cannot be used in between. Close it with
    /// `defer { reader.endObject() }` around the reads.
    ///
    /// The closure form above cannot assign to `let` properties: capturing
    /// `self` in a closure would read it before it is initialised. A model
    /// that wants immutable fields opens the object, reads into locals, and
    /// assigns once at the end.
    @_lifetime(&self)
    public mutating func beginObject() throws -> JSON.Reader {
        skipWhitespace()
        let start = offset
        guard currentByte == .openBrace else {
            throw JSON.DecodeError.unexpectedToken(offset: start)
        }
        let outerDepth = depth
        try enterContainer()
        // The reader walks a copy of the decoder and borrows the parent's
        // cursor and depth for the write-back in `endObject`.
        let child = self
        let offsetRef = MutableRef(&offset)
        let depthRef = MutableRef(&depth)
        return JSON.Reader(
            decoder: child,
            offsetRef: offsetRef,
            depthRef: depthRef,
            start: start,
            outerDepth: outerDepth)
    }
}

extension JSON.Reader {
    /// Closes the object `beginObject` opened and moves the decoder past it.
    public mutating func endObject() {
        let end = endOffset()
        offsetRef.value = end
        depthRef.value = outerDepth
    }

    /// Steps through the rest of the object and returns the offset past it.
    mutating func endOffset() -> Int {
        if !finished {
            // A jump to the matching brace from the cursor: the keys before
            // it were already walked, so only the rest of the object is
            // scanned. `depth` is how many containers of this object are
            // open at the cursor, normally one.
            end = self.decoder.index.value.containerEnd(
                from: cursor,
                depth: self.decoder.depth &- outerDepth)
                ?? self.decoder.input.count
            cursor = end
            finished = true
        }
        return end
    }
}

// MARK: - Test hooks

extension JSON.Reader {
    /// The walk position, for tests that pin the forward-only invariant.
    var testCursor: Int { cursor }

}
