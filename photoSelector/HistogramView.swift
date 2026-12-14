//
//  HistogramView.swift
//  photoSelector
//
//  キヤノンのカメラ背面液晶の再生表示に倣ったヒストグラム。
//  - 輝度：黒背景に白いグラフ、横軸を縦線で5分割
//  - RGB：R・G・Bのグラフを縦に3段並べる
//

import SwiftUI
import AppKit
import ImageIO

enum HistogramMode: String, CaseIterable, Identifiable {
    case brightness
    case rgb

    var id: String { rawValue }

    var label: String {
        switch self {
        case .brightness: return "輝度"
        case .rgb: return "RGB"
        }
    }
}

struct HistogramData: Sendable {
    var luminance: [Int]
    var red: [Int]
    var green: [Int]
    var blue: [Int]
}

/// ヒストグラムの計算とキャッシュ。
final class HistogramGenerator: @unchecked Sendable {
    static let shared = HistogramGenerator()

    private let cache = NSCache<NSURL, HistogramBox>()
    private let queue = DispatchQueue(label: "photoSelector.histogram", qos: .userInitiated)

    private final class HistogramBox {
        let data: HistogramData
        init(_ data: HistogramData) { self.data = data }
    }

    private init() {
        cache.countLimit = 300
    }

    func cachedHistogram(for url: URL) -> HistogramData? {
        cache.object(forKey: url as NSURL)?.data
    }

    func histogram(for url: URL) async -> HistogramData? {
        if let cached = cachedHistogram(for: url) { return cached }
        return await withCheckedContinuation { continuation in
            queue.async {
                let result = Self.compute(url: url)
                if let result {
                    self.cache.setObject(HistogramBox(result), forKey: url as NSURL)
                }
                continuation.resume(returning: result)
            }
        }
    }

    /// 縮小画像（RAWは埋め込みプレビュー）から256階調のヒストグラムを作る。
    /// カメラ同様、現像済み（sRGB）の画像を対象にする。
    private static func compute(url: URL) -> HistogramData? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        // RAWはカメラが書き込んだ埋め込みプレビュー（JPEG）を使う。カメラ背面の
        // ヒストグラムと同じ元データになり、RAW現像よりはるかに速い。
        // 埋め込みプレビューが無い場合だけRAWから生成する。
        // RAW以外はEXIFの小さなサムネールを避けるため、常に本画像から縮小する。
        let isRAW = PhotoItem.rawExtensions.contains(url.pathExtension.lowercased())
        let sourceOption = isRAW
            ? kCGImageSourceCreateThumbnailFromImageIfAbsent
            : kCGImageSourceCreateThumbnailFromImageAlways
        let options: [CFString: Any] = [
            sourceOption: true,
            kCGImageSourceThumbnailMaxPixelSize: 512,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }

        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return nil }
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }

        var lum = [Int](repeating: 0, count: 256)
        var r = [Int](repeating: 0, count: 256)
        var g = [Int](repeating: 0, count: 256)
        var b = [Int](repeating: 0, count: 256)
        var i = 0
        let count = pixels.count
        while i < count {
            let rv = Int(pixels[i])
            let gv = Int(pixels[i + 1])
            let bv = Int(pixels[i + 2])
            r[rv] += 1
            g[gv] += 1
            b[bv] += 1
            // ITU-R BT.601 の輝度（整数演算）
            lum[(rv * 299 + gv * 587 + bv * 114 + 500) / 1000] += 1
            i += 4
        }
        return HistogramData(luminance: lum, red: r, green: g, blue: b)
    }
}

/// プレビューペイン下部に表示するヒストグラム。
struct PhotoHistogramView: View {
    let url: URL
    /// 矢印キーでの連続移動中は計算を止める（キャッシュ済みなら表示する）
    let allowsComputation: Bool
    let mode: HistogramMode

    @State private var data: HistogramData?
    @State private var dataURL: URL?

    var body: some View {
        Group {
            switch mode {
            case .brightness:
                HistogramGraph(bins: data?.luminance, fill: Color(white: 0.92))
                    .frame(height: 64)
            case .rgb:
                VStack(spacing: 3) {
                    HistogramGraph(bins: data?.red, fill: Color(red: 1.0, green: 0.25, blue: 0.2))
                    HistogramGraph(bins: data?.green, fill: Color(red: 0.3, green: 0.95, blue: 0.3))
                    HistogramGraph(bins: data?.blue, fill: Color(red: 0.3, green: 0.5, blue: 1.0))
                }
                .frame(height: 120)
            }
        }
        .opacity(dataURL == url ? 1 : 0.35)
        .task(id: HistogramRequest(url: url, allowsComputation: allowsComputation)) {
            await load()
        }
    }

    @MainActor
    private func load() async {
        if let cached = HistogramGenerator.shared.cachedHistogram(for: url) {
            data = cached
            dataURL = url
            return
        }
        guard allowsComputation else { return }
        let result = await HistogramGenerator.shared.histogram(for: url)
        guard !Task.isCancelled else { return }
        data = result
        dataURL = result == nil ? nil : url
    }

    private struct HistogramRequest: Hashable {
        let url: URL
        let allowsComputation: Bool
    }
}

/// 1チャンネル分のグラフ。黒背景・枠線・横軸5分割の縦線。
private struct HistogramGraph: View {
    let bins: [Int]?
    let fill: Color

    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            context.fill(Path(rect), with: .color(.black))

            if let bins, bins.count == 256 {
                // 両端（黒つぶれ・白飛び）の突出で全体が潰れないよう、
                // 縦軸は端を除いた最大値で正規化し、端は上限でクリップする。
                let peak = max(1, bins[1..<255].max() ?? 1)
                let scale = Double(size.height) / Double(peak)
                let step = Double(size.width) / 256.0
                var path = Path()
                path.move(to: CGPoint(x: 0, y: size.height))
                for (index, value) in bins.enumerated() {
                    let h = min(Double(size.height), Double(value) * scale)
                    let y = Double(size.height) - h
                    path.addLine(to: CGPoint(x: Double(index) * step, y: y))
                    path.addLine(to: CGPoint(x: Double(index + 1) * step, y: y))
                }
                path.addLine(to: CGPoint(x: size.width, y: size.height))
                path.closeSubpath()
                context.fill(path, with: .color(fill))
            }

            // 横軸を5分割する縦線（グラフの上に重ねる）
            var grid = Path()
            for i in 1..<5 {
                let x = (size.width * CGFloat(i) / 5).rounded() + 0.5
                grid.move(to: CGPoint(x: x, y: 0))
                grid.addLine(to: CGPoint(x: x, y: size.height))
            }
            context.stroke(grid, with: .color(Color(white: 0.5)), lineWidth: 1)
            context.stroke(Path(rect.insetBy(dx: 0.5, dy: 0.5)), with: .color(Color(white: 0.6)), lineWidth: 1)
        }
    }
}
