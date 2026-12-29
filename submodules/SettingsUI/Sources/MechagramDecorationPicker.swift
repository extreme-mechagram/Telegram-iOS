import Foundation
import UIKit
import AsyncDisplayKit
import Display
import AccountContext
import AvatarNode
import TelegramCore
import TelegramPresentationData

/// A grid of live previews: the frames around the account's own photo, or the banners.
final class MechagramDecorationPicker: ViewController, UICollectionViewDataSource, UICollectionViewDelegate {
    enum Kind {
        case frames
        case banners
    }

    private let context: AccountContext
    private let kind: Kind
    private let peer: EnginePeer?
    private let items: [(id: String, title: String)]
    private var selected: String
    private let apply: (String) -> Void
    private let presentationData: PresentationData
    private let collection: UICollectionView
    private let flow = UICollectionViewFlowLayout()

    /// `selected` and what `apply` receives: a preset, or an empty string for none.
    init(context: AccountContext, kind: Kind, peer: EnginePeer?, selected: String, apply: @escaping (String) -> Void) {
        self.context = context
        self.kind = kind
        self.peer = peer
        self.selected = selected
        self.apply = apply
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }
        switch kind {
        case .frames:
            self.items = [(id: "", title: "Без рамки")] + MechagramFrameArt.all.map { (id: "art:" + $0.id, title: $0.title) }
        case .banners:
            self.items = [(id: "", title: "Без баннера")] + MechagramBanner.all + [(id: "image", title: "Своя картинка…")]
        }
        self.collection = UICollectionView(frame: CGRect(), collectionViewLayout: self.flow)
        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: self.presentationData))
        self.navigationItem.title = kind == .frames ? "Рамка аватара" : "Баннер профиля"
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadDisplayNode() {
        self.displayNode = ASDisplayNode()
        self.displayNode.backgroundColor = self.presentationData.theme.list.blocksBackgroundColor
        self.collection.backgroundColor = .clear
        self.collection.contentInsetAdjustmentBehavior = .never
        self.collection.alwaysBounceVertical = true
        self.collection.dataSource = self
        self.collection.delegate = self
        self.collection.register(MechagramDecorationCell.self, forCellWithReuseIdentifier: "cell")
        self.displayNode.view.addSubview(self.collection)
        self.displayNodeDidLoad()
    }

    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        let top = self.navigationLayout(layout: layout).navigationFrame.maxY
        self.collection.frame = CGRect(x: 0.0, y: top, width: layout.size.width, height: max(0.0, layout.size.height - top))
        self.collection.contentInset = UIEdgeInsets(top: 0.0, left: 0.0, bottom: layout.intrinsicInsets.bottom, right: 0.0)
        let inset = layout.safeInsets.left + 16.0
        let width = floor((layout.size.width - inset * 2.0 - 12.0) / 2.0)
        self.flow.sectionInset = UIEdgeInsets(top: 16.0, left: inset, bottom: 16.0, right: inset)
        self.flow.minimumInteritemSpacing = 12.0
        self.flow.minimumLineSpacing = 12.0
        self.flow.itemSize = CGSize(width: max(1.0, width), height: self.kind == .frames ? 184.0 : 124.0)
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        return self.items.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "cell", for: indexPath)
        if let cell = cell as? MechagramDecorationCell {
            let item = self.items[indexPath.item]
            cell.update(context: self.context, theme: self.presentationData.theme, kind: self.kind, peer: self.peer, id: item.id, title: item.title, isSelected: item.id == self.selected)
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        let id = self.items[indexPath.item].id
        UISelectionFeedbackGenerator().selectionChanged()
        if self.kind == .banners && id == "image" {
            // The picture is chosen in the settings screen, which stores it.
            self.apply(id)
            let _ = (self.navigationController as? NavigationController)?.popViewController(animated: true)
            return
        }
        self.selected = id
        self.apply(id)
        for path in collectionView.indexPathsForVisibleItems {
            (collectionView.cellForItem(at: path) as? MechagramDecorationCell)?.setChosen(self.items[path.item].id == id, theme: self.presentationData.theme)
        }
    }
}

private final class MechagramDecorationCell: UICollectionViewCell {
    private let avatarNode = AvatarNode(font: avatarPlaceholderFont(size: 32.0))
    private let art = MechagramFrameArtView(frame: CGRect())
    private let banner = MechagramBannerView(frame: CGRect())
    private let label = UILabel()
    private var kind: MechagramDecorationPicker.Kind = .frames
    private var preset = ""

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.contentView.layer.cornerRadius = 18.0
        self.contentView.clipsToBounds = true
        self.contentView.addSubview(self.banner)
        self.contentView.addSubview(self.avatarNode.view)
        self.contentView.addSubview(self.art)
        self.contentView.addSubview(self.label)
        self.avatarNode.isUserInteractionEnabled = false
        self.label.textAlignment = .center
        self.label.font = Font.medium(14.0)
        self.isAccessibilityElement = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(context: AccountContext, theme: PresentationTheme, kind: MechagramDecorationPicker.Kind, peer: EnginePeer?, id: String, title: String, isSelected: Bool) {
        self.kind = kind
        self.preset = id
        self.contentView.backgroundColor = theme.list.itemBlocksBackgroundColor
        self.label.text = title
        self.accessibilityLabel = title
        let isPainted = kind == .banners && !id.isEmpty && id != "image"
        self.label.textColor = isPainted ? .white : theme.list.itemPrimaryTextColor
        self.banner.update(style: isPainted ? id : nil, imagePath: nil)
        self.avatarNode.isHidden = kind != .frames
        self.art.isHidden = kind != .frames
        if kind == .frames, let peer {
            self.avatarNode.setPeer(context: context, theme: theme, peer: peer, displayDimensions: CGSize(width: 80.0, height: 80.0))
        }
        self.setChosen(isSelected, theme: theme)
        self.setNeedsLayout()
    }

    func setChosen(_ isSelected: Bool, theme: PresentationTheme) {
        self.contentView.layer.borderWidth = isSelected ? 2.5 : 0.0
        self.contentView.layer.borderColor = theme.list.itemAccentColor.cgColor
        self.accessibilityTraits = isSelected ? [.button, .selected] : .button
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let bounds = self.contentView.bounds
        let avatarSize: CGFloat = 80.0
        self.avatarNode.frame = CGRect(x: floor((bounds.width - avatarSize) / 2.0), y: 34.0, width: avatarSize, height: avatarSize)
        self.art.frame = self.avatarNode.frame
        self.banner.frame = bounds
        self.label.frame = CGRect(x: 8.0, y: self.kind == .frames ? bounds.height - 34.0 : floor((bounds.height - 22.0) / 2.0), width: max(0.0, bounds.width - 16.0), height: 22.0)
        if self.kind == .frames {
            self.art.update(preset: self.preset, avatarSize: avatarSize, maxPixelSize: 1152)
        }
    }
}
