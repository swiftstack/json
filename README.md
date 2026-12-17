# JSON

JSON implementation written in Swift, following the simdjson design.

## Package.swift

```swift
.package(url: "https://github.com/swiftstack/json.git", .branch("dev"))
```

## Usage

```swift
import JSON

@JSONDecodable
@JSONEncodable
struct User {
    var id: Int
    var name: String
}

let input = Array(#"{"id":1,"name":"Ann"}"#.utf8)
let user = try JSON.decode(User.self, from: input.span)
let encoded = try JSON.encode(user)
```

## Progress

The parser is being rebuilt pass by pass, the way simdjson does it.

- [x] Stage 1. Structural indexing and UTF-8 validation
- [x] Stage 2. Structural characters (commas, colons, brackets)
- [x] Stage 3. Escape decoding
- [x] Stage 4. Value parsing straight from the masks, no intermediate tape

SwiftStack: 7393 ops/s
Foundation: 1145 ops/s
