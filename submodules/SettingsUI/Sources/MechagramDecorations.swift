import Foundation
import UIKit
import ImageIO
import AppBundle

/// Painted avatar frames: `MechagramFrame_<id>.webp`, a sheet of 6 x 5 steps of one loop. The avatar's circle is in the
/// middle of a step and takes 1 / 1.75 of its side.
public enum MechagramFrameArt {
    public static let all: [(id: String, title: String)] = [
        ("sakura", "Сакура"), ("dragon", "Дракон"), ("cosmos", "Космос"), ("royal", "Корона"), ("cyber", "Кибер-кот"),
        ("ice", "Лёд"), ("demon", "Демон"), ("ocean", "Океан"), ("samurai", "Самурай"),
        ("storm", "Гроза"), ("phoenix", "Феникс"), ("steampunk", "Стимпанк"), ("newyear", "Новый год"), ("halloween", "Хэллоуин"),
        ("candy", "Сладости"), ("magic", "Магия"), ("egypt", "Египет"), ("kitsune", "Кицунэ")
    ]
    static let columns = 6
    static let rows = 5
    static let duration = 2.5
    static let scale: CGFloat = 1.75

    public static func title(preset: String) -> String? {
        return self.all.first(where: { "art:" + $0.id == preset })?.title
    }

    fileprivate static func image(id: String, maxPixelSize: Int?) -> CGImage? {
        guard let path = getAppBundle().path(forResource: "MechagramFrame_" + id, ofType: "webp"), let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else {
            return nil
        }
        if let maxPixelSize {
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: maxPixelSize, kCGImageSourceShouldCacheImmediately: true]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }
}

/// One animated frame around an avatar centred in this view.
public final class MechagramFrameArtView: UIView {
    private let sheetLayer = CALayer()
    private var preset = ""

    override public init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.sheetLayer.contentsGravity = .resizeAspect
        self.layer.addSublayer(self.sheetLayer)
    }

    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// `preset` is "art:<id>"; any other shows nothing.
    public func update(preset: String, avatarSize: CGFloat, maxPixelSize: Int? = nil) {
        let side = avatarSize * MechagramFrameArt.scale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.sheetLayer.frame = CGRect(x: self.bounds.midX - side / 2.0, y: self.bounds.midY - side / 2.0, width: side, height: side)
        CATransaction.commit()

        guard self.preset != preset else {
            return
        }
        self.preset = preset
        self.sheetLayer.contents = nil
        self.sheetLayer.removeAnimation(forKey: "steps")
        guard preset.hasPrefix("art:") else {
            return
        }
        let id = String(preset.dropFirst(4))
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let image = MechagramFrameArt.image(id: id, maxPixelSize: maxPixelSize)
            DispatchQueue.main.async {
                guard let self, self.preset == preset, let image else {
                    return
                }
                self.show(image)
            }
        }
    }

    private func show(_ image: CGImage) {
        let size = CGSize(width: 1.0 / CGFloat(MechagramFrameArt.columns), height: 1.0 / CGFloat(MechagramFrameArt.rows))
        let steps = (0 ..< MechagramFrameArt.columns * MechagramFrameArt.rows).map { index in
            return CGRect(origin: CGPoint(x: CGFloat(index % MechagramFrameArt.columns) * size.width, y: CGFloat(index / MechagramFrameArt.columns) * size.height), size: size)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.sheetLayer.contents = image
        self.sheetLayer.contentsRect = steps[0]
        CATransaction.commit()
        if !UIAccessibility.isReduceMotionEnabled {
            let animation = CAKeyframeAnimation(keyPath: "contentsRect")
            animation.values = steps.map { NSValue(cgRect: $0) }
            animation.calculationMode = .discrete
            animation.duration = MechagramFrameArt.duration
            animation.repeatCount = .infinity
            animation.isRemovedOnCompletion = false
            self.sheetLayer.add(animation, forKey: "steps")
        }
    }
}

public enum MechagramBanner {
    public static let all: [(id: String, title: String)] = [
        ("aurora", "Сияние"), ("sunset", "Закат"), ("ocean", "Глубина"), ("candy", "Конфета"), ("lava", "Лава"), ("night", "Ночь"), ("gold", "Золото"), ("forest", "Лес")
    ]

    public static func title(style: String?) -> String? {
        return style == "image" ? "Своя картинка" : self.all.first(where: { $0.id == style })?.title
    }

    /// Two colours of the ground and three of the moving light.
    fileprivate static func colors(_ id: String) -> [UInt32]? {
        switch id {
        case "aurora": return [0x0b1f3a, 0x123c4a, 0x27e0a3, 0x3b82f6, 0x9b5cff]
        case "sunset": return [0x4a1942, 0xc2410c, 0xff7a59, 0xffc24b, 0xff4f8b]
        case "ocean": return [0x061a40, 0x0353a4, 0x00b4d8, 0x3a86ff, 0x2dd4bf]
        case "candy": return [0x7b2ff7, 0xd6409f, 0xff8fd8, 0x8ec5ff, 0xffb38a]
        case "lava": return [0x2b0504, 0x7f1010, 0xff4d1c, 0xffa62b, 0xd90429]
        case "night": return [0x0b0b1e, 0x1f1b4d, 0x5b4bdb, 0x2a6fdb, 0x8f4bd8]
        case "gold": return [0x2a1c08, 0x6b4a12, 0xf5c451, 0xb9802b, 0xffe9a8]
        case "forest": return [0x07211a, 0x14532d, 0x34d399, 0x84cc16, 0x0ea5a5]
        default: return nil
        }
    }
}

/// The profile's banner: slow light over a two-colour ground, or the user's picture.
public final class MechagramBannerView: UIView {
    private let ground = CAGradientLayer()
    private let lights = (0 ..< 3).map { _ in CAGradientLayer() }
    private let picture = UIImageView()
    private let shade = CAGradientLayer()
    private var key: String?
    private var animatedSize = CGSize()

    override public init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.clipsToBounds = true
        self.ground.startPoint = CGPoint(x: 0.0, y: 0.0)
        self.ground.endPoint = CGPoint(x: 1.0, y: 1.0)
        self.layer.addSublayer(self.ground)
        for light in self.lights {
            light.type = .radial
            light.startPoint = CGPoint(x: 0.5, y: 0.5)
            light.endPoint = CGPoint(x: 1.0, y: 1.0)
            self.layer.addSublayer(light)
        }
        self.picture.contentMode = .scaleAspectFill
        self.picture.clipsToBounds = true
        self.addSubview(self.picture)
        // The name and the buttons stay readable over any picture.
        self.shade.colors = [UIColor(white: 0.0, alpha: 0.18).cgColor, UIColor(white: 0.0, alpha: 0.0).cgColor, UIColor(white: 0.0, alpha: 0.42).cgColor]
        self.shade.locations = [0.0, 0.35, 1.0]
        self.layer.addSublayer(self.shade)
    }

    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func update(style: String?, imagePath: String?) {
        let key = style.map { $0 + "|" + ($0 == "image" ? (imagePath ?? "") : "") }
        self.isHidden = style == nil
        guard self.key != key else {
            return
        }
        self.key = key
        self.picture.image = nil
        self.picture.isHidden = style != "image"
        if let style, let colors = MechagramBanner.colors(style) {
            self.ground.colors = colors[0 ..< 2].map { MechagramBannerView.color($0, alpha: 1.0).cgColor }
            for (light, color) in zip(self.lights, colors[2...]) {
                light.colors = [MechagramBannerView.color(color, alpha: 0.75).cgColor, MechagramBannerView.color(color, alpha: 0.0).cgColor]
            }
        } else if let imagePath {
            self.ground.colors = [UIColor.darkGray.cgColor, UIColor.black.cgColor]
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let image = UIImage(contentsOfFile: imagePath)
                DispatchQueue.main.async {
                    guard let self, self.key == key else {
                        return
                    }
                    self.picture.image = image
                }
            }
        }
        for light in self.lights {
            light.isHidden = style == "image"
        }
        self.setNeedsLayout()
    }

    private static func color(_ rgb: UInt32, alpha: CGFloat) -> UIColor {
        return UIColor(red: CGFloat((rgb >> 16) & 0xff) / 255.0, green: CGFloat((rgb >> 8) & 0xff) / 255.0, blue: CGFloat(rgb & 0xff) / 255.0, alpha: alpha)
    }

    override public func layoutSubviews() {
        super.layoutSubviews()
        let size = self.bounds.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.ground.frame = self.bounds
        self.picture.frame = self.bounds
        self.shade.frame = self.bounds
        let side = max(size.width, size.height) * 1.1
        let centers = [CGPoint(x: 0.15, y: 0.2), CGPoint(x: 0.9, y: 0.35), CGPoint(x: 0.5, y: 0.95)]
        for (light, center) in zip(self.lights, centers) {
            light.bounds = CGRect(x: 0.0, y: 0.0, width: side, height: side)
            light.position = CGPoint(x: size.width * center.x, y: size.height * center.y)
        }
        CATransaction.commit()

        // The header changes its height on every scroll step; the drift is only re-made for a new width.
        guard size.width > 0.0, self.animatedSize.width != size.width, !UIAccessibility.isReduceMotionEnabled else {
            return
        }
        self.animatedSize = size
        for (index, light) in self.lights.enumerated() {
            let drift = CABasicAnimation(keyPath: "transform.translation")
            let x = size.width * (index == 1 ? -0.45 : 0.4)
            drift.fromValue = NSValue(cgSize: CGSize(width: -x * 0.3, height: -18.0))
            drift.toValue = NSValue(cgSize: CGSize(width: x, height: index == 2 ? -50.0 : 40.0))
            drift.duration = 7.0 + Double(index) * 2.3
            drift.autoreverses = true
            drift.repeatCount = .infinity
            drift.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            drift.isRemovedOnCompletion = false
            light.add(drift, forKey: "drift")
        }
    }
}
