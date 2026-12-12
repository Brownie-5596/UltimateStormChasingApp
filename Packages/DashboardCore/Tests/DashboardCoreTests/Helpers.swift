import Foundation
import XCTest

func fixture(_ name: String) throws -> Data {
    guard let url = Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil) else {
        throw XCTSkip("missing fixture \(name)")
    }
    return try Data(contentsOf: url)
}

func utc(_ s: String) -> Date {
    let f = ISO8601DateFormatter()
    return f.date(from: s)!
}
