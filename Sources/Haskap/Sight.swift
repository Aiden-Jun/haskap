import AppKit
import HaskapCore
import ScreenCaptureKit
import Vision

/// Pictures of one window. They stay in memory and are never saved.
@MainActor final class Sight {
    let brain: Brain
    private var names: [String: String?] = [:]
    private var crops: [Int: [UInt8]] = [:]
    /// A stand-in picture for the self-test.
    var sample: Shot?
    init(_ b: Brain) { brain = b }

    struct Shot { let image: CGImage; let frame: CGRect; var scale: CGFloat { CGFloat(image.width) / max(frame.width, 1) } }

    nonisolated static var allowed: Bool { CGPreflightScreenCaptureAccess() }

    func shoot(_ pid: pid_t, _ window: CGRect) async throws -> Shot? {
        if let sample { return sample }
        guard Self.allowed else { return nil }
        let c = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let mine = c.windows.filter { $0.owningApplication?.processID == pid && $0.windowLayer == 0 }
        func far(_ r: CGRect) -> CGFloat { abs(r.minX - window.minX) + abs(r.minY - window.minY) + abs(r.width - window.width) + abs(r.height - window.height) }
        guard let w = mine.min(by: { far($0.frame) < far($1.frame) }) else { return nil }
        let filter = SCContentFilter(desktopIndependentWindow: w), cfg = SCStreamConfiguration()
        let s = CGFloat(filter.pointPixelScale)
        cfg.width = Int(w.frame.width * s); cfg.height = Int(w.frame.height * s); cfg.showsCursor = false; cfg.ignoreShadowsSingleWindow = true
        return Shot(image: try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg), frame: w.frame)
    }

    func crop(_ s: Shot, _ r: CGRect) -> CGImage? {
        s.image.cropping(to: CGRect(x: (r.minX - s.frame.minX) * s.scale, y: (r.minY - s.frame.minY) * s.scale, width: r.width * s.scale, height: r.height * s.scale).integral)
    }

    static func png(_ i: CGImage, width: Int, height: Int, box: CGRect? = nil) -> Data? {
        guard let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.interpolationQuality = .high
        c.draw(i, in: CGRect(x: 0, y: 0, width: width, height: height))
        if let box { c.setStrokeColor(CGColor(srgbRed: 0.88, green: 0, blue: 0, alpha: 1)); c.setLineWidth(3); c.stroke(CGRect(x: box.minX, y: CGFloat(height) - box.maxY, width: box.width, height: box.height)) }
        return c.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    static func gray(_ i: CGImage, _ w: Int, _ h: Int) -> [UInt8] {
        var px = [UInt8](repeating: 0, count: w * h)
        px.withUnsafeMutableBytes { b in
            let c = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            c?.interpolationQuality = .medium; c?.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return px
    }

    /// Names one icon, remembering the answer by app and picture.
    func name(_ i: CGImage, app: String) async throws -> String? {
        let key = app + Self.gray(i, 16, 16).map { String(UnicodeScalar(65 + $0 / 32)) }.joined()
        if let known = names[key] { return known }
        guard let d = Self.png(i, width: 192, height: 192) else { return nil }
        let n = try await brain.nameIcon(d, app: app)
        names[key] = .some(n)
        return n
    }

    func nameIcons(_ s: Snapshot, pid: pid_t, window: CGRect) async throws -> Snapshot {
        var out = s
        let blank = s.elements.indices.filter { !s.elements[$0].isNamed && s.elements[$0].frame.width <= 80 && s.elements[$0].frame.height <= 80 }
        guard !blank.isEmpty, let shot = try await shoot(pid, window) else { return s }
        for i in blank.prefix(Limits.iconsPerRound) {
            try Task.checkCancellation()
            let f = s.elements[i].frame, side = max(f.width, f.height) + 8
            if let c = crop(shot, CGRect(x: f.midX - side / 2, y: f.midY - side / 2, width: side, height: side)), let n = try await name(c, app: s.app) { out.elements[i].label = n }
        }
        return out
    }

    nonisolated static func lines(_ i: CGImage) async -> [(String, CGRect)] {
        await Task.detached {
            let r = VNRecognizeTextRequest(); r.recognitionLevel = .accurate; r.usesLanguageCorrection = false
            try? VNImageRequestHandler(cgImage: i).perform([r])
            return (r.results ?? []).compactMap { o in o.topCandidates(1).first.map { ($0.string, CGRect(x: o.boundingBox.minX, y: 1 - o.boundingBox.maxY, width: o.boundingBox.width, height: o.boundingBox.height)) } }
        }.value
    }

    /// Finds things to click from the picture: recognised text, then icons on the named row, then a point from the thinker.
    func see(_ goal: String, app: String, pid: pid_t, window: CGRect) async throws -> [Element] {
        guard let shot = try await shoot(pid, window) else { return [] }
        let f = shot.frame
        let lines = await Self.lines(shot.image).map { ($0.0, CGRect(x: f.minX + $0.1.minX * f.width, y: f.minY + $0.1.minY * f.height, width: $0.1.width * f.width, height: $0.1.height * f.height)) }
        var id = -100, found: [Element] = []
        func add(_ role: Role, _ label: String, _ r: CGRect, row: String? = nil) {
            id -= 1; found.append(Element(id: id, role: role, label: label, row: row, frame: r))
            if let c = crop(shot, r.insetBy(dx: -6, dy: -6)) { crops[id] = Self.gray(c, 24, 24) }
        }
        switch Shortlist.row(goal, lines.map(\.0)) {
        case .one(let name):
            let t = lines.first { $0.0 == name }!.1
            let band = CGRect(x: f.minX, y: t.midY - 17, width: f.width, height: 34)
            if let strip = crop(shot, band) {
                let w = Int(f.width), skip = lines.filter { abs($0.1.midY - t.midY) < 12 }.map { Int($0.1.minX - f.minX) - 4...Int($0.1.maxX - f.minX) + 4 }
                for s in Shortlist.shapes(gray: Self.gray(strip, w, 34), width: w, height: 34, skip: skip, gap: 8, size: 8...40).prefix(8) {
                    let r = CGRect(x: f.minX + CGFloat(s.lowerBound + s.upperBound) / 2 - 17, y: t.midY - 17, width: 34, height: 34)
                    if let c = crop(shot, r), let n = try await self.name(c, app: app) { add(.button, n, r, row: name) }
                }
            }
            add(.row, name, t); return found
        case .several: throw Stopped("More than one row matches. Tell me which one.")
        case .none: break
        }
        // A recognised label that shares a word with the request may be the control itself.
        let g = Set(Shortlist.words(goal)).subtracting(["the", "a", "to", "my", "this", "open", "click", "press", "on", "and"])
        for l in lines where !g.isDisjoint(with: Shortlist.words(l.0)) && l.0.count < 40 { add(.button, l.0, l.1) }
        if !found.isEmpty { return found }

        guard let small = Self.png(shot.image, width: 896, height: Int(896 * f.height / f.width)), let p = try await brain.point(goal, png: small) else { return [] }
        let at = CGPoint(x: f.minX + p.x * f.width, y: f.minY + p.y * f.height)
        // In lists of similar rows, pointing picked the wrong row too often to trust.
        if let near = lines.first(where: { abs($0.1.midY - at.y) < 20 }), lines.filter({ abs($0.1.minX - near.1.minX) < 6 }).count >= 6, at.x > near.1.maxX { return [] }
        let band = CGRect(x: f.minX, y: max(f.minY, at.y - 45), width: f.width, height: 90).intersection(f)
        guard let c = crop(shot, band), let d = Self.png(c, width: Int(band.width), height: Int(band.height), box: CGRect(x: at.x - band.minX - 17, y: at.y - band.minY - 17, width: 34, height: 34)),
              try await brain.spotLooksRight(goal, png: d) >= Limits.spot else { return [] }
        add(.spot, "marked spot", CGRect(x: at.x - 17, y: at.y - 17, width: 34, height: 34))
        return found
    }

    /// Whether the picture under a seen control is still the same.
    func unchanged(_ e: Element, pid: pid_t, window: CGRect) async -> Bool {
        guard let old = crops[e.id], let shot = try? await shoot(pid, window), let c = crop(shot, e.frame.insetBy(dx: -6, dy: -6)) else { return false }
        let now = Self.gray(c, 24, 24)
        return zip(old, now).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) } / old.count < 12
    }
}
