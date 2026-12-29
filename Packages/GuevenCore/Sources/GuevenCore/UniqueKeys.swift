import Foundation

/// Listenzeile mit stabiler, eindeutiger Kennung.
public struct Keyed<Element>: Identifiable {
    public let id: String
    public let offset: Int
    public let element: Element
}

public extension Sequence {
    /// Kennung aus dem Inhalt; kommt derselbe Schlüssel mehrfach vor, wird er durchgezählt.
    func keyed(by key: (Element) -> String) -> [Keyed<Element>] {
        var seen: [String: Int] = [:]
        return enumerated().map { offset, element in
            let base = key(element)
            let n = seen[base, default: 0]
            seen[base] = n + 1
            return Keyed(id: n == 0 ? base : "\(base)#\(n)", offset: offset, element: element)
        }
    }
}
