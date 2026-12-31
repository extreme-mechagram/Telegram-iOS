import Foundation
import UIKit
import Display
import SwiftSignalKit
import ComponentFlow
import TelegramCore
import AccountContext
import TelegramPresentationData
import PhotoResources
import UniversalMediaPlayer
import MusicAlbumArtResources

/// The profile's music: a card in the cover's colour, the cover with play and pause, the title over the artist, and a
/// pattern that comes up towards the right edge.
final class MechagramMusicCardComponent: Component {
    static let height: CGFloat = 92.0
    static let cardHeight: CGFloat = 80.0

    let context: AccountContext
    let file: TelegramMediaFile
    let title: String
    let artist: String
    let theme: PresentationTheme
    /// An SF Symbol's name, or an empty string for a plain card.
    let pattern: String
    let action: () -> Void

    init(context: AccountContext, file: TelegramMediaFile, title: String, artist: String, theme: PresentationTheme, pattern: String, action: @escaping () -> Void) {
        self.context = context
        self.file = file
        self.title = title
        self.artist = artist
        self.theme = theme
        self.pattern = pattern
        self.action = action
    }

    static func ==(lhs: MechagramMusicCardComponent, rhs: MechagramMusicCardComponent) -> Bool {
        return lhs.context === rhs.context && lhs.file.fileId == rhs.file.fileId && lhs.title == rhs.title && lhs.artist == rhs.artist && lhs.theme === rhs.theme && lhs.pattern == rhs.pattern
    }

    /// The cover's strongest hue, toned so that white text reads on it. Nil when the cover can't be read.
    private static func cardColor(cover: UIImage) -> UIColor? {
        guard let image = cover.cgImage else {
            return nil
        }
        let side = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                return false
            }
            context.draw(image, in: CGRect(x: 0.0, y: 0.0, width: CGFloat(side), height: CGFloat(side)))
            return true
        }
        guard drawn else {
            return nil
        }
        // Colourful pixels vote for their hue; the winner's average is the card's colour.
        let hueCount = 12
        var weights = [CGFloat](repeating: 0.0, count: hueCount)
        var reds = weights
        var greens = weights
        var blues = weights
        var brightnessSum: CGFloat = 0.0
        var count: CGFloat = 0.0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            // The rounded corners are see-through.
            guard pixels[index + 3] > 250 else {
                continue
            }
            let red = CGFloat(pixels[index]) / 255.0
            let green = CGFloat(pixels[index + 1]) / 255.0
            let blue = CGFloat(pixels[index + 2]) / 255.0
            var hue: CGFloat = 0.0
            var saturation: CGFloat = 0.0
            var brightness: CGFloat = 0.0
            UIColor(red: red, green: green, blue: blue, alpha: 1.0).getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
            brightnessSum += brightness
            count += 1.0
            let weight = saturation * brightness
            guard saturation > 0.15, brightness > 0.12 else {
                continue
            }
            let bin = min(hueCount - 1, max(0, Int(hue * CGFloat(hueCount))))
            weights[bin] += weight
            reds[bin] += red * weight
            greens[bin] += green * weight
            blues[bin] += blue * weight
        }
        guard count > 0.0 else {
            return nil
        }
        guard let bin = weights.indices.max(by: { weights[$0] < weights[$1] }), weights[bin] > count * 0.02 else {
            // A black and white cover.
            return UIColor(white: min(0.42, max(0.16, brightnessSum / count * 0.5)), alpha: 1.0)
        }
        var hue: CGFloat = 0.0
        var saturation: CGFloat = 0.0
        var brightness: CGFloat = 0.0
        UIColor(red: reds[bin] / weights[bin], green: greens[bin] / weights[bin], blue: blues[bin] / weights[bin], alpha: 1.0).getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
        // Yellow and green are bright by nature, so they go darker than blue and red do.
        let isLightHue = hue > 0.1 && hue < 0.55
        return UIColor(hue: hue, saturation: min(0.78, max(0.4, saturation)), brightness: min(isLightHue ? 0.56 : 0.74, max(0.36, brightness)), alpha: 1.0)
    }

    /// Rows of the symbol, from nothing at the middle to the full strength at the right edge. A template image.
    private static func patternImage(symbol: String, size: CGSize) -> UIImage? {
        guard !symbol.isEmpty, size.width > 1.0, let image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17.0, weight: .regular))?.withTintColor(.black, renderingMode: .alwaysOriginal) else {
            return nil
        }
        let step = CGSize(width: 34.0, height: 27.0)
        let start = size.width * 0.38
        return UIGraphicsImageRenderer(size: size).image { rendererContext in
            let context = rendererContext.cgContext
            for row in 0 ..< Int(ceil(size.height / step.height)) + 1 {
                var x = size.width - 14.0 - (row % 2 == 0 ? 0.0 : step.width / 2.0)
                var column = 0
                while x > start {
                    let progress = (x - start) / (size.width - start)
                    context.saveGState()
                    context.translateBy(x: x, y: CGFloat(row) * step.height + 13.0)
                    context.rotate(by: ((row + column) % 2 == 0 ? 0.3 : -0.25))
                    image.draw(in: CGRect(x: -image.size.width / 2.0, y: -image.size.height / 2.0, width: image.size.width, height: image.size.height), blendMode: .normal, alpha: progress * progress)
                    context.restoreGState()
                    x -= step.width
                    column += 1
                }
            }
        }.withRenderingMode(.alwaysTemplate)
    }

    final class View: UIView {
        private let cardView = UIView()
        private let patternView = UIImageView()
        private let coverPlaceholder = UIImageView()
        private let coverView = TransformImageView(frame: CGRect())
        private let coverShade = UIView()
        private let playIcon = UIImageView()
        private let bars = (0 ..< 4).map { _ in CALayer() }
        private let titleLabel = UILabel()
        private let artistLabel = UILabel()
        private let timeLabel = UILabel()
        private let progressTrack = CALayer()
        private let progressFill = CALayer()

        private var component: MechagramMusicCardComponent?
        private let stateDisposable = MetaDisposable()
        private var status: MediaPlayerStatus?
        private var duration: Int = 0
        private var cardColor: UIColor?
        private var patternKey: String?

        override init(frame: CGRect) {
            super.init(frame: frame)

            self.cardView.layer.cornerRadius = 20.0
            self.cardView.clipsToBounds = true
            self.addSubview(self.cardView)
            self.cardView.addSubview(self.patternView)
            // A disc, for a track without a cover.
            self.coverPlaceholder.image = UIImage(systemName: "opticaldisc", withConfiguration: UIImage.SymbolConfiguration(pointSize: 34.0, weight: .light)) ?? UIImage(systemName: "music.note", withConfiguration: UIImage.SymbolConfiguration(pointSize: 30.0, weight: .regular))
            self.coverPlaceholder.contentMode = .center
            self.coverPlaceholder.layer.cornerRadius = 14.0
            self.coverPlaceholder.clipsToBounds = true
            self.cardView.addSubview(self.coverPlaceholder)
            self.coverView.imageUpdated = { [weak self] image in
                guard let self else {
                    return
                }
                if image == nil {
                    self.coverView.layer.contents = nil
                }
                self.coverPlaceholder.isHidden = image != nil
                self.cardColor = image.flatMap(MechagramMusicCardComponent.cardColor(cover:))
                UIView.animate(withDuration: 0.25) {
                    self.applyColors()
                }
            }
            self.cardView.addSubview(self.coverView)
            self.coverShade.backgroundColor = UIColor(white: 0.0, alpha: 0.32)
            self.coverShade.layer.cornerRadius = 14.0
            self.cardView.addSubview(self.coverShade)
            self.playIcon.image = UIImage(systemName: "play.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 22.0, weight: .semibold))
            self.playIcon.tintColor = .white
            self.playIcon.contentMode = .center
            self.cardView.addSubview(self.playIcon)
            for bar in self.bars {
                bar.backgroundColor = UIColor.white.cgColor
                bar.cornerRadius = 2.0
                bar.isHidden = true
                self.cardView.layer.addSublayer(bar)
            }
            self.titleLabel.font = Font.semibold(17.0)
            self.artistLabel.font = Font.regular(15.0)
            self.timeLabel.font = Font.with(size: 12.0, design: .regular, weight: .regular, traits: .monospacedNumbers)
            for label in [self.titleLabel, self.artistLabel, self.timeLabel] {
                self.cardView.addSubview(label)
            }
            self.progressFill.anchorPoint = CGPoint(x: 0.0, y: 0.5)
            self.cardView.layer.addSublayer(self.progressTrack)
            self.cardView.layer.addSublayer(self.progressFill)

            self.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.tapped(_:))))
            self.isAccessibilityElement = true
            self.accessibilityTraits = .button
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        deinit {
            self.stateDisposable.dispose()
        }

        private var isPlaying: Bool {
            guard let status = self.status else {
                return false
            }
            switch status.status {
            case .playing:
                return true
            case let .buffering(_, whilePlaying, _, _):
                return whilePlaying
            case .paused:
                return false
            }
        }

        @objc private func tapped(_ recognizer: UITapGestureRecognizer) {
            guard let component = self.component else {
                return
            }
            // The cover controls this track once it is the current one; before that a tap starts it like the rest does.
            if self.status != nil && recognizer.location(in: self.cardView).x < 80.0 {
                component.context.sharedContext.mediaManager.playlistControl(.playback(.togglePlayPause), type: .music)
            } else {
                component.action()
            }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if self.window != nil {
                self.updateStatus()
            }
        }

        private func applyColors() {
            guard let component = self.component else {
                return
            }
            let theme = component.theme
            let primary = self.cardColor == nil ? theme.list.itemPrimaryTextColor : UIColor.white
            let secondary = self.cardColor == nil ? theme.list.itemSecondaryTextColor : UIColor(white: 1.0, alpha: 0.72)
            self.cardView.backgroundColor = self.cardColor ?? theme.list.itemBlocksBackgroundColor
            self.coverPlaceholder.backgroundColor = theme.list.itemSecondaryTextColor.withMultipliedAlpha(0.18)
            self.coverPlaceholder.tintColor = theme.list.itemSecondaryTextColor
            self.titleLabel.textColor = primary
            self.artistLabel.textColor = secondary
            self.timeLabel.textColor = secondary
            self.patternView.tintColor = primary
            self.patternView.alpha = self.cardColor == nil ? 0.08 : 0.2
            self.progressTrack.backgroundColor = secondary.withMultipliedAlpha(0.25).cgColor
            self.progressFill.backgroundColor = (self.cardColor == nil ? theme.list.itemAccentColor : UIColor.white).cgColor
        }

        private func updateStatus() {
            let isPlaying = self.isPlaying
            // The cover stays clean until the track is the player's.
            self.coverShade.isHidden = self.status == nil
            self.playIcon.isHidden = isPlaying || self.status == nil
            for (index, bar) in self.bars.enumerated() {
                bar.isHidden = !isPlaying
                if !isPlaying || UIAccessibility.isReduceMotionEnabled {
                    bar.removeAnimation(forKey: "level")
                } else if bar.animation(forKey: "level") == nil {
                    let animation = CAKeyframeAnimation(keyPath: "transform.scale.y")
                    let levels: [[Double]] = [[0.35, 0.9, 0.5, 1.0, 0.35], [0.8, 0.4, 1.0, 0.55, 0.8], [0.5, 1.0, 0.35, 0.8, 0.5], [0.9, 0.5, 0.75, 0.3, 0.9]]
                    animation.values = levels[index]
                    animation.duration = 0.85 + Double(index) * 0.13
                    animation.repeatCount = .infinity
                    animation.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 4)
                    animation.isRemovedOnCompletion = false
                    bar.add(animation, forKey: "level")
                }
            }

            var position = 0.0
            var remaining = 0.0
            if let status = self.status, status.duration.isFinite, status.duration > 0.0 {
                position = status.timestamp
                if case .playing = status.status {
                    position += (CACurrentMediaTime() - status.generationTimestamp) * status.baseRate
                    remaining = max(0.0, status.duration - position) / max(0.1, status.baseRate)
                }
                position = min(1.0, max(0.0, position / status.duration))
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.progressTrack.isHidden = self.status == nil
            self.progressFill.isHidden = self.status == nil
            self.progressFill.transform = CATransform3DMakeScale(max(0.0001, position), 1.0, 1.0)
            CATransaction.commit()
            self.progressFill.removeAnimation(forKey: "progress")
            if remaining > 0.0 {
                let animation = CABasicAnimation(keyPath: "transform.scale.x")
                animation.fromValue = position
                animation.toValue = 1.0
                animation.duration = remaining
                self.progressFill.add(animation, forKey: "progress")
            }
        }

        func update(component: MechagramMusicCardComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            let previousFileId = self.component?.file.fileId
            self.component = component

            let size = CGSize(width: availableSize.width, height: MechagramMusicCardComponent.height)
            let cardFrame = CGRect(x: 16.0, y: 0.0, width: max(1.0, size.width - 32.0), height: MechagramMusicCardComponent.cardHeight)
            let coverFrame = CGRect(x: 8.0, y: 8.0, width: 64.0, height: 64.0)
            self.cardView.frame = cardFrame
            self.coverPlaceholder.frame = coverFrame
            self.coverView.frame = coverFrame
            self.coverShade.frame = coverFrame
            self.playIcon.frame = coverFrame

            if previousFileId != component.file.fileId {
                self.status = nil
                self.duration = 0
                self.cardColor = nil
                self.coverPlaceholder.isHidden = false
                self.coverView.reset()
                for attribute in component.file.attributes {
                    if case let .Audio(_, duration, _, _, _) = attribute {
                        self.duration = duration
                    }
                }
                let reference: FileMediaReference = .standalone(media: component.file)
                let albumArt = SharedMediaPlaybackAlbumArt(
                    thumbnailResource: ExternalMusicAlbumArtResource(file: reference, title: component.title, performer: component.artist, isThumbnail: true),
                    fullSizeResource: ExternalMusicAlbumArtResource(file: reference, title: component.title, performer: component.artist, isThumbnail: false)
                )
                self.coverView.setSignal(playerAlbumArt(engine: component.context.engine, fileReference: reference, albumArt: albumArt, thumbnail: false, drawPlaceholderWhenEmpty: false))

                let fileId = component.file.fileId
                let accountId = component.context.account.id
                self.stateDisposable.set((component.context.sharedContext.mediaManager.globalMediaPlayerState
                |> deliverOnMainQueue).start(next: { [weak self] value in
                    guard let self else {
                        return
                    }
                    var status: MediaPlayerStatus?
                    if let (account, stateOrLoading, type) = value, account.id == accountId, type == .music, case let .state(state) = stateOrLoading, let source = state.item.playbackData?.source, case let .telegramFile(reference, _, _) = source, reference.media.fileId == fileId {
                        status = state.status
                    }
                    if self.status != status {
                        self.status = status
                        self.updateStatus()
                    }
                }))
            }
            self.coverView.asyncLayout()(TransformImageArguments(corners: ImageCorners(radius: 14.0), imageSize: coverFrame.size, boundingSize: coverFrame.size, intrinsicInsets: UIEdgeInsets()))()

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (index, bar) in self.bars.enumerated() {
                bar.bounds = CGRect(x: 0.0, y: 0.0, width: 4.0, height: 26.0)
                bar.position = CGPoint(x: coverFrame.midX + (CGFloat(index) - 1.5) * 8.0, y: coverFrame.midY)
            }
            let progressFrame = CGRect(x: 0.0, y: cardFrame.height - 3.0, width: cardFrame.width, height: 3.0)
            self.progressTrack.frame = progressFrame
            self.progressFill.bounds = CGRect(origin: CGPoint(), size: progressFrame.size)
            self.progressFill.position = CGPoint(x: 0.0, y: progressFrame.midY)
            CATransaction.commit()

            let patternKey = "\(component.pattern)-\(cardFrame.width)"
            if self.patternKey != patternKey {
                self.patternKey = patternKey
                self.patternView.image = MechagramMusicCardComponent.patternImage(symbol: component.pattern, size: cardFrame.size)
            }
            self.patternView.frame = CGRect(origin: CGPoint(), size: cardFrame.size)
            self.applyColors()

            self.titleLabel.text = component.title
            self.artistLabel.text = component.artist
            self.timeLabel.text = self.duration > 0 ? String(format: "%d:%02d", self.duration / 60, self.duration % 60) : ""
            let timeSize = self.timeLabel.sizeThatFits(CGSize(width: 80.0, height: 20.0))
            self.timeLabel.frame = CGRect(x: cardFrame.width - 14.0 - ceil(timeSize.width), y: 43.0, width: ceil(timeSize.width), height: 16.0)
            let textX = coverFrame.maxX + 12.0
            self.titleLabel.frame = CGRect(x: textX, y: 18.0, width: max(1.0, cardFrame.width - 14.0 - textX), height: 22.0)
            self.artistLabel.frame = CGRect(x: textX, y: 41.0, width: max(1.0, self.timeLabel.frame.minX - 8.0 - textX), height: 20.0)
            self.accessibilityLabel = component.title + ", " + component.artist

            self.updateStatus()
            return size
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, transition: transition)
    }
}
