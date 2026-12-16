import UIKit

/// デコレーションリボンの柄。模様の画像（Assets の Deco_〇〇）は色を持たず、
/// R・G・B に「色1・色2・色3 の量」を入れてある（残りは地の色）。選んだ色から配色を作って塗る
enum DecoPattern: String, CaseIterable {
    case check, stripe, paisley, camo, lace, raimon, bubble, zebra, tiger, leopard, giraffe, cow, snake, pawCat, pawDog

    var name: String {
        switch self {
        case .check: return tr("チェック", "Check")
        case .stripe: return tr("ストライプ", "Stripe")
        case .paisley: return tr("ペイズリー", "Paisley")
        case .camo: return tr("迷彩", "Camouflage")
        case .lace: return tr("レース", "Lace")
        case .raimon: return tr("雷文", "Greek key")
        case .bubble: return tr("バブルドット", "Bubble dots")
        case .zebra: return tr("ゼブラ柄", "Zebra")
        case .tiger: return tr("トラ柄", "Tiger")
        case .leopard: return tr("ヒョウ柄", "Leopard")
        case .giraffe: return tr("キリン柄", "Giraffe")
        case .cow: return tr("牛柄", "Cow")
        case .snake: return tr("蛇柄", "Snake")
        case .pawCat: return tr("猫の足跡", "Cat paw prints")
        case .pawDog: return tr("犬の足跡", "Dog paw prints")
        }
    }

    /// 地の色・色1・色2・色3（選んだ色 c から作る）
    func palette(_ c0: UIColor, rainbow: Bool = false) -> [UIColor] {
        // 白を選んだとき、白い部分のある柄は模様が見えなくなるので、色の部分をほんの少しだけグレーにする
        var c = c0
        if !rainbow, [.bubble, .raimon, .check, .paisley].contains(self) {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            c0.getRed(&r, green: &g, blue: &b, alpha: &a)
            if min(r, g, b) > 0.92 { c = UIColor(white: 0.85, alpha: a) }
        }
        func d(_ t: CGFloat) -> UIColor { c.blended(with: .black, amount: t) }
        func l(_ t: CGFloat) -> UIColor { c.blended(with: .white, amount: t) }
        let w = UIColor.white
        switch self {
        case .check: return [l(0.85), c, d(0.4), c]
        case .stripe: return [c, c, d(0.55), l(0.7)]
        case .paisley: return [c, d(0.5), d(0.78), l(0.92)]
        case .camo: return [c, d(0.45), d(0.78), l(0.35)]
        case .lace: return [c, l(0.85), l(0.6), c]          // 地＝チュール、色1＝レース、色2＝網目（B は透け具合）
        case .raimon: return [w, c, c, c]
        case .bubble: return [c, c, c, w]
        case .zebra: return [c, c, d(0.88), c]
        case .tiger: return [c, c, d(0.88), c]
        case .leopard: return [l(0.35), d(0.15), d(0.88), c]
        case .giraffe:
            // レインボー・マーブルは地も模様も同じ色が掛かって薄く見えるので、模様をはっきり暗くする
            return rainbow ? [c, d(0.62), d(0.62), d(0.62)] : [l(0.8), d(0.3), c, c]
        case .cow: return [c, c, d(0.88), c]
        case .snake: return [c, d(0.5), d(0.85), l(0.6)]
        case .pawCat, .pawDog: return [c, c, d(0.88), c]
        }
    }

    /// レインボー・マーブルのときも白のままにする部分（地の色＝0、色1〜3＝1〜3）
    var fixedWhiteSlot: Int? {
        switch self {
        case .check, .raimon: return 0
        case .stripe, .bubble, .paisley: return 3
        default: return nil
        }
    }

    /// 白のままにする部分の量（白＝1）。レインボー・マーブル用
    func whiteMask(block: Bool = false) -> UIImage? {
        guard let slot = fixedWhiteSlot, let wt = weights(block: block) else { return nil }
        let key = "\(rawValue)|mask|\(block)"
        Self.lock.lock()
        if let img = Self.imageCache[key] { Self.lock.unlock(); return img }
        Self.lock.unlock()
        let n = wt.w * wt.h
        var out = [UInt8](repeating: 255, count: n * 4)
        for i in 0..<n {
            let w1 = Int(wt.px[i * 4]), w2 = Int(wt.px[i * 4 + 1]), w3 = Int(wt.px[i * 4 + 2])
            let v: Int
            switch slot {
            case 0: v = max(0, 255 - w1 - w2 - w3)
            case 1: v = w1
            case 2: v = w2
            default: v = w3
            }
            let b = UInt8(min(255, v))
            out[i * 4] = b; out[i * 4 + 1] = b; out[i * 4 + 2] = b
        }
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: Data(out) as CFData),
              let cg = CGImage(width: wt.w, height: wt.h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: wt.w * 4,
                               space: cs, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        let img = UIImage(cgImage: cg)
        Self.lock.lock(); Self.imageCache[key] = img; Self.lock.unlock()
        return img
    }

    /// 透ける柄か（レースはチュールが透ける）
    var isTranslucent: Bool { self == .lace }

    // MARK: 画像を作る

    private struct Weights { let w: Int; let h: Int; let px: [UInt8] }
    private static var weightCache: [String: Weights] = [:]
    private static var imageCache: [String: UIImage] = [:]
    private static let lock = NSLock()

    /// 模様の重み（R・G・B）を読み込む
    /// ブロック用の別の模様があるか（雷文は帯の柄だと面に余白が出るので、うず巻きを敷き詰めた模様を使う）
    var hasBlockVariant: Bool { self == .raimon }

    private func weights(block: Bool = false) -> Weights? {
        let name = block && hasBlockVariant ? "Deco_\(rawValue)_block" : "Deco_\(rawValue)"
        Self.lock.lock(); defer { Self.lock.unlock() }
        if let w = Self.weightCache[name] { return w }
        guard let cg = UIImage(named: name)?.cgImage else { return nil }
        let w = cg.width, h = cg.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        let r = Weights(w: w, h: h, px: px)
        Self.weightCache[name] = r
        return r
    }

    /// 一覧の見本用の小さい画像（1/4 の大きさ。作る手間が 1/16 で済む）
    func previewImage(_ c: UIColor, rainbow: Bool = false, block: Bool = false) -> UIImage {
        image(c, rainbow: rainbow, step: 4, block: block)
    }

    /// 選んだ色で塗った模様の画像（同じ柄・同じ色は使い回す）。step > 1 なら間引いた小さい画像
    func image(_ c: UIColor, rainbow: Bool = false, step: Int = 1, block: Bool = false) -> UIImage {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        let key = "\(rawValue)|\(rainbow)|\(step)|\(block && hasBlockVariant)|\(String(format: "%.3f,%.3f,%.3f", r, g, b))"
        Self.lock.lock()
        if let img = Self.imageCache[key] { Self.lock.unlock(); return img }
        Self.lock.unlock()
        guard let wt = weights(block: block) else { return UIImage() }
        let pal = palette(c, rainbow: rainbow).map { col -> (Float, Float, Float) in
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            col.getRed(&r, green: &g, blue: &b, alpha: &a)
            return (Float(r), Float(g), Float(b))
        }
        let st = max(1, step)
        let ow = wt.w / st, oh = wt.h / st
        let n = ow * oh
        var out = [UInt8](repeating: 255, count: n * 4)
        for i in 0..<n {
            let j = ((i / ow) * st) * wt.w + (i % ow) * st     // 元の画像での位置
            let w1 = Float(wt.px[j * 4]) / 255, w2 = Float(wt.px[j * 4 + 1]) / 255, w3 = Float(wt.px[j * 4 + 2]) / 255
            var rr: Float, gg: Float, bb: Float, alpha: Float = 1
            if isTranslucent {
                // レース：B は透け具合
                let w0 = max(0, 1 - w1 - w2)
                rr = pal[0].0 * w0 + pal[1].0 * w1 + pal[2].0 * w2
                gg = pal[0].1 * w0 + pal[1].1 * w1 + pal[2].1 * w2
                bb = pal[0].2 * w0 + pal[1].2 * w1 + pal[2].2 * w2
                alpha = w3
            } else {
                let w0 = max(0, 1 - w1 - w2 - w3)
                rr = pal[0].0 * w0 + pal[1].0 * w1 + pal[2].0 * w2 + pal[3].0 * w3
                gg = pal[0].1 * w0 + pal[1].1 * w1 + pal[2].1 * w2 + pal[3].1 * w3
                bb = pal[0].2 * w0 + pal[1].2 * w1 + pal[2].2 * w2 + pal[3].2 * w3
            }
            // 透ける部分は色に透け具合を掛けておく（premultiplied）
            out[i * 4] = UInt8(max(0, min(255, rr * alpha * 255)))
            out[i * 4 + 1] = UInt8(max(0, min(255, gg * alpha * 255)))
            out[i * 4 + 2] = UInt8(max(0, min(255, bb * alpha * 255)))
            out[i * 4 + 3] = UInt8(max(0, min(255, alpha * 255)))
        }
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: Data(out) as CFData),
              let cg = CGImage(width: ow, height: oh, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: ow * 4,
                               space: cs, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return UIImage() }
        let img = UIImage(cgImage: cg)
        Self.lock.lock()
        // 色を何度も変えると画像がたまるので、ある程度たまったら捨てる（メモリを使いすぎない）
        if Self.imageCache.count > 80 { Self.imageCache.removeAll() }
        Self.imageCache[key] = img
        Self.lock.unlock()
        return img
    }
}

/// デコレーションの柄を貼る形
enum DecoBase: String, CaseIterable, Codable, Identifiable {
    case ribbon, metallic, block
    var id: String { rawValue }
    var name: String {
        switch self {
        case .ribbon: return tr("リボン", "Ribbon")
        case .metallic: return tr("ブラシ", "Brush")
        case .block: return tr("ブロック", "Block")
        }
    }
}
