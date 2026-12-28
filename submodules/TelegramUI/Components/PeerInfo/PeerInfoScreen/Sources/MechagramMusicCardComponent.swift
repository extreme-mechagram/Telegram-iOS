import Foundation
import UIKit
import Display
import SwiftSignalKit
import ComponentFlow
import TelegramCore
import AccountContext
import PhotoResources
import UniversalMediaPlayer
import MusicAlbumArtResources

/// The profile's music: the cover with play and pause, the title over the artist, the time and the progress.
final class MechagramMusicCardComponent: Component {
    static let height: CGFloat = 52.0

    let context: AccountContext
    let file: TelegramMediaFile
    let title: String
    let artist: String
    let backgroundColor: UIColor
    let primaryColor: UIColor
    let secondaryColor: UIColor
    let accentColor: UIColor
    let action: () -> Void

    init(context: AccountContext, file: TelegramMediaFile, title: String, artist: String, backgroundColor: UIColor, primaryColor: UIColor, secondaryColor: UIColor, accentColor: UIColor, action: @escaping () -> Void) {
        self.context = context
        self.file = file
        self.title = title
        self.artist = artist
        self.backgroundColor = backgroundColor
        self.primaryColor = primaryColor
        self.secondaryColor = secondaryColor
        self.accentColor = accentColor
        self.action = action
    }

    static func ==(lhs: MechagramMusicCardComponent, rhs: MechagramMusicCardComponent) -> Bool {
        return lhs.context === rhs.context && lhs.file.fileId == rhs.file.fileId && lhs.title == rhs.title && lhs.artist == rhs.artist && lhs.backgroundColor == rhs.backgroundColor && lhs.primaryColor == rhs.primaryColor && lhs.secondaryColor == rhs.secondaryColor && lhs.accentColor == rhs.accentColor
    }

    final class View: UIView {
        private let cardView = UIView()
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

        override init(frame: CGRect) {
            super.init(frame: frame)

            self.cardView.layer.cornerRadius = 14.0
            self.cardView.clipsToBounds = true
            self.addSubview(self.cardView)
            self.cardView.addSubview(self.coverView)
            self.coverShade.backgroundColor = UIColor(white: 0.0, alpha: 0.32)
            self.coverShade.layer.cornerRadius = 9.0
            self.cardView.addSubview(self.coverShade)
            self.playIcon.image = UIImage(systemName: "play.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 14.0, weight: .semibold))
            self.playIcon.tintColor = .white
            self.playIcon.contentMode = .center
            self.cardView.addSubview(self.playIcon)
            for bar in self.bars {
                bar.backgroundColor = UIColor.white.cgColor
                bar.cornerRadius = 1.25
                bar.isHidden = true
                self.cardView.layer.addSublayer(bar)
            }
            self.titleLabel.font = Font.semibold(14.0)
            self.artistLabel.font = Font.regular(12.0)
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
            if self.status != nil && recognizer.location(in: self.cardView).x < 52.0 {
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

        private func updateStatus() {
            let isPlaying = self.isPlaying
            self.playIcon.isHidden = isPlaying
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
            let cardFrame = CGRect(x: 16.0, y: 0.0, width: max(1.0, size.width - 32.0), height: 44.0)
            let coverFrame = CGRect(x: 5.0, y: 5.0, width: 34.0, height: 34.0)
            self.cardView.frame = cardFrame
            self.cardView.backgroundColor = component.backgroundColor
            self.coverView.frame = coverFrame
            self.coverShade.frame = coverFrame
            self.playIcon.frame = coverFrame

            if previousFileId != component.file.fileId {
                self.status = nil
                self.duration = 0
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
                self.coverView.setSignal(playerAlbumArt(engine: component.context.engine, fileReference: reference, albumArt: albumArt, thumbnail: true, emptyColor: component.accentColor))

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
            self.coverView.asyncLayout()(TransformImageArguments(corners: ImageCorners(radius: 9.0), imageSize: coverFrame.size, boundingSize: coverFrame.size, intrinsicInsets: UIEdgeInsets()))()

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (index, bar) in self.bars.enumerated() {
                bar.bounds = CGRect(x: 0.0, y: 0.0, width: 2.5, height: 15.0)
                bar.position = CGPoint(x: coverFrame.midX + (CGFloat(index) - 1.5) * 4.5, y: coverFrame.midY)
            }
            let progressFrame = CGRect(x: 0.0, y: cardFrame.height - 2.0, width: cardFrame.width, height: 2.0)
            self.progressTrack.frame = progressFrame
            self.progressTrack.backgroundColor = component.secondaryColor.withMultipliedAlpha(0.25).cgColor
            self.progressFill.bounds = CGRect(origin: CGPoint(), size: progressFrame.size)
            self.progressFill.position = CGPoint(x: 0.0, y: progressFrame.midY)
            self.progressFill.backgroundColor = component.accentColor.cgColor
            CATransaction.commit()

            self.titleLabel.text = component.title
            self.titleLabel.textColor = component.primaryColor
            self.artistLabel.text = component.artist
            self.artistLabel.textColor = component.secondaryColor
            self.timeLabel.text = self.duration > 0 ? String(format: "%d:%02d", self.duration / 60, self.duration % 60) : ""
            self.timeLabel.textColor = component.secondaryColor
            let timeSize = self.timeLabel.sizeThatFits(CGSize(width: 80.0, height: 20.0))
            self.timeLabel.frame = CGRect(x: cardFrame.width - 12.0 - ceil(timeSize.width), y: 14.0, width: ceil(timeSize.width), height: 16.0)
            let textX = coverFrame.maxX + 10.0
            let textWidth = max(1.0, self.timeLabel.frame.minX - 8.0 - textX)
            self.titleLabel.frame = CGRect(x: textX, y: 5.0, width: textWidth, height: 18.0)
            self.artistLabel.frame = CGRect(x: textX, y: 23.0, width: textWidth, height: 15.0)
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
