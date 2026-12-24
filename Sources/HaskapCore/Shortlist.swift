import Foundation

public enum RowMatch: Equatable { case none, one(String), several([String]) }

public enum Shortlist {
    static let stop: Set<String> = ["the", "a", "an", "to", "my", "this", "that", "in", "on", "of", "for", "me", "it",
        "please", "and", "with", "from", "up", "is", "email", "file", "note"]
    static let same: [[String]] = [
        ["delete", "trash", "remove", "bin", "rid", "discard"], ["reply", "answer", "respond"],
        ["new", "compose", "write", "create", "make", "add", "start"], ["settings", "preferences", "options"],
        ["search", "find", "look"], ["star", "favourite", "favorite", "flag", "important"], ["edit", "rename", "change"],
        ["share", "send", "forward"], ["download", "save", "export"], ["close", "quit", "exit", "dismiss"],
        ["back", "previous"], ["next", "forward", "continue"], ["ok", "okay", "yes", "confirm", "accept"],
    ]
    static let related: [String: Set<String>] = {
        var m: [String: Set<String>] = [:]
        for g in same { for w in g { m[w, default: []].formUnion(g) } }
        return m
    }()

    /// True when the request only names this control, as in "open the bin", so one click finishes it.
    public static func names(_ goal: String, _ e: Element) -> Bool {
        let filler: Set<String> = ["click", "press", "tap", "hit", "open", "show", "select", "choose", "on", "the", "a", "my", "me", "in", "at", "of", "to", "please", "button", "icon", "tab", "link"]
        let asked = Set(words(goal)).subtracting(filler), label = Set(words(e.label))
        let near = label.union(words(e.place ?? "")).union(words(e.row ?? "")).union(["menu"])
        return !asked.isDisjoint(with: label) && asked.isSubset(of: near)
    }

    public static func words(_ s: String) -> [String] {
        s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }

    public static func rank(_ goal: String, _ elements: [Element]) -> [Element] {
        let g = Set(words(goal)).subtracting(stop)
        let wide = g.reduce(into: Set<String>()) { $0.formUnion(related[$1] ?? []) }
        func score(_ e: Element) -> Double {
            let l = Set(words(e.label))
            var s = 3 * Double(l.intersection(g).count) + 2 * Double(l.subtracting(g).intersection(wide).count)
            if let r = e.row, r != e.label { s += 2 * Double(Set(words(r)).intersection(g).count) }
            if let p = e.place { s += 2 * Double(Set(words(p)).intersection(g).count) - 0.3 }
            if e.inMenu { s += 4 }
            switch e.role {
            case .button, .menuItem, .link, .tab, .field, .area: s += 0.6
            case .row, .text: s += 0.2
            default: s += 0.4
            }
            if !e.isNamed { s -= 0.5 }
            return s
        }
        return elements.enumerated().map { ($0.offset, score($0.element), $0.element) }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }.map(\.2)
    }

    /// Which row the request names. Code decides this because the models pick wrong rows in crowded lists.
    public static func row(_ goal: String, _ rows: [String]) -> RowMatch {
        let g = Set(words(goal))
        let hits = rows.filter { r in
            let w = words(r).filter { !["pdf", "jpg", "png", "txt", "docx", "kb", "mb"].contains($0) }
            return !w.isEmpty && w.contains { !stop.contains($0) } && Set(w).isSubset(of: g)
        }
        guard let best = hits.map({ words($0).count }).max() else { return .none }
        let top = hits.filter { words($0).count == best }
        return top.count == 1 ? .one(top[0]) : .several(top)
    }

    /// Drops controls that belong to other rows once the row is known.
    public static func keep(row: String, _ elements: [Element]) -> [Element] {
        elements.filter { $0.row == nil || $0.row == row }
    }

    /// Unique names for the models to choose from.
    public static func menu(_ elements: [Element]) -> [(name: String, element: Element)] {
        var seen: [String: Int] = [:]
        return elements.map { e in
            let n = e.described; seen[n, default: 0] += 1
            return (seen[n]! == 1 ? n : "\(n) (\(seen[n]!))", e)
        }
    }

    /// Finds separate shapes along one row of greyscale pixels, skipping known text.
    public static func shapes(gray: [UInt8], width: Int, height: Int, skip: [ClosedRange<Int>],
                              gap: Int, size: ClosedRange<Int>) -> [ClosedRange<Int>] {
        guard width > 0, height > 0, gray.count >= width * height else { return [] }
        var count = [Int](repeating: 0, count: 256)
        for v in gray { count[Int(v)] += 1 }
        let ground = count.indices.max { count[$0] < count[$1] }!
        var out: [ClosedRange<Int>] = []
        for x in 0..<width where !skip.contains(where: { $0.contains(x) }) {
            guard (0..<height).contains(where: { abs(Int(gray[$0 * width + x]) - ground) > 60 }) else { continue }
            if let l = out.last, x - l.upperBound <= gap { out[out.count - 1] = l.lowerBound...x } else { out.append(x...x) }
        }
        return out.filter { size.contains($0.count) }
    }
}
