// Temporary: measures the pictures from the visual check, and prints what it finds as text.
//   CUT   text the phone shortened (outlined in magenta by the test), as read from the picture
//   LAP   places where two lines of text lie on top of each other
//   EDGE  text that touches the left or right edge of the screen
//   T     every line of text on the page: x y width height, in points, then the words
import AppKit
import Vision

struct Pixels {
    let width: Int, height: Int, data: [UInt8]
    let image: CGImage
    init?(_ url: URL) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        self.image = image
        width = image.width; height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        data = bytes
    }
    func rgb(_ x: Int, _ y: Int) -> (Int, Int, Int) { let i = (y * width + x) * 4; return (Int(data[i]), Int(data[i + 1]), Int(data[i + 2])) }

    /// The boxes around each connected patch of pixels that match.
    func patches(_ matches: (Int, Int, Int) -> Bool) -> [(box: CGRect, count: Int)] {
        var mask = [Bool](repeating: false, count: width * height)
        for y in 0..<height { for x in 0..<width { let p = rgb(x, y); mask[y * width + x] = matches(p.0, p.1, p.2) } }
        var found: [(CGRect, Int)] = []
        for start in mask.indices where mask[start] {
            var stack = [start], count = 0
            mask[start] = false
            var x0 = width, x1 = 0, y0 = height, y1 = 0
            while let i = stack.popLast() {
                let x = i % width, y = i / width
                count += 1; x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
                for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] where nx >= 0 && ny >= 0 && nx < width && ny < height && mask[ny * width + nx] {
                    mask[ny * width + nx] = false; stack.append(ny * width + nx)
                }
            }
            found.append((CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1), count))
        }
        return found
    }
}

func read(_ image: CGImage, _ size: CGSize) -> [(CGRect, String)] {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = false
    try? VNImageRequestHandler(cgImage: image).perform([request])
    return (request.results ?? []).compactMap { line in
        guard let text = line.topCandidates(1).first?.string else { return nil }
        let b = line.boundingBox
        return (CGRect(x: b.minX * size.width, y: (1 - b.maxY) * size.height, width: b.width * size.width, height: b.height * size.height), text)
    }.sorted { ($0.0.minY, $0.0.minX) < ($1.0.minY, $1.0.minX) }
}

func words(_ lines: [(CGRect, String)], in box: CGRect) -> String {
    lines.filter { line in
        let shared = line.0.intersection(box)
        return !shared.isNull && shared.width * shared.height > 0.35 * line.0.width * line.0.height
    }.map(\.1).joined(separator: " / ")
}
func show(_ r: CGRect) -> String { "\(Int(r.minX.rounded())) \(Int(r.minY.rounded())) \(Int(r.width.rounded())) \(Int(r.height.rounded()))" }

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
let round = folder.lastPathComponent
let screenWidth: CGFloat = round.hasPrefix("small") ? 375 : 440
let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "png" }.sorted { $0.path < $1.path }

for file in files where file.lastPathComponent.contains("-marked-") {
    guard let pixels = Pixels(file) else { print("PAGE \(round)/\(file.lastPathComponent) UNREADABLE"); continue }
    let scale = CGFloat(pixels.width) / screenWidth
    let size = CGSize(width: screenWidth, height: CGFloat(pixels.height) / scale)
    let lines = read(pixels.image, size)
    print("PAGE \(round) \(file.deletingPathExtension().lastPathComponent)")
    for patch in pixels.patches({ $0 > 215 && $1 < 70 && $2 > 215 }) where patch.box.width > 10 * scale && patch.box.height > 8 * scale {
        let box = CGRect(x: patch.box.minX / scale, y: patch.box.minY / scale, width: patch.box.width / scale, height: patch.box.height / scale)
        print("  CUT \(show(box)) | \(words(lines, in: box))")
    }
    let blocks = file.deletingLastPathComponent().appendingPathComponent(file.lastPathComponent.replacingOccurrences(of: "-marked-", with: "-blocks-"))
    if let flat = Pixels(blocks) {
        for patch in flat.patches({ $0 > 185 && $1 < 88 && $2 < 88 }) where patch.box.width >= 5 && patch.box.height >= 3 && Double(patch.count) > 0.6 * patch.box.width * patch.box.height {
            print("  LAP \(show(patch.box)) | \(words(lines, in: patch.box.insetBy(dx: -30, dy: -12)))")
        }
        for patch in flat.patches({ $0 > 185 && $1 < 165 && $2 < 165 && $0 - $1 > 60 }) where patch.box.height >= 5 && patch.box.width >= 8 && (patch.box.minX < 1 || patch.box.maxX > screenWidth - 1) {
            print("  EDGE \(show(patch.box)) | \(words(lines, in: patch.box.insetBy(dx: -4, dy: -6)))")
        }
    }
    for line in lines { print("  T \(show(line.0)) | \(line.1)") }
    let plain = URL(fileURLWithPath: file.path.replacingOccurrences(of: "-marked-", with: "-plain-"))
    if let same = Pixels(plain), same.data.count == pixels.data.count {
        var different = 0
        for i in stride(from: 0, to: same.data.count, by: 4) where abs(Int(same.data[i]) - Int(pixels.data[i])) > 60 { different += 1 }
        print("  SAME-AS-UNMARKED \(String(format: "%.3f", 100 * Double(different) / Double(same.data.count / 4)))% of pixels differ")
    }
}
