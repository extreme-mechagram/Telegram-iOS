import Foundation
import UIKit
import AsyncDisplayKit
import Display
import AccountContext
import TelegramCore
import LocalizedPeerData
import TelegramPresentationData
import TelegramUIPreferences
import SwiftSignalKit
import UniformTypeIdentifiers
import ImageIO
import CoreText
import AvatarNode

/// The Visualgram row's icon in the settings.
public let mechagramSettingsIcon: UIImage? = renderSettingsIcon(name: "Item List/Icons/Effect", backgroundColors: [UIColor(rgb: 0xff4f9a), UIColor(rgb: 0x7b5cff)])

/// The profile's music card pattern: an SF Symbol's name, or an empty string for none.
public func mechagramMusicPattern() -> String {
    return UserDefaults.standard.string(forKey: "mechagram.visual.musicPattern") ?? "pawprint.fill"
}

/// The mod's settings.
public func exteraPortSettingsController(context: AccountContext) -> ViewController {
    return MechagramVisualController(context: context, page: .root)
}

/// Whose profile is shown as the account's own.
public func mechagramPersonaController(context: AccountContext) -> ViewController {
    return MechagramVisualController(context: context, page: .persona)
}

private enum MechagramSettingsPage {
    case root
    case persona
    case avatar
    case background
    case name
    case music
    case balances
    case gifts
    case appearance
    case chats

    var title: String {
        switch self {
        case .root: return "Visualgram"
        case .persona: return "Чужой профиль"
        case .avatar: return "Аватар"
        case .background: return "Баннер и фон"
        case .name: return "Имя и номер"
        case .music: return "Музыка"
        case .balances: return "Баланс и рейтинг"
        case .gifts: return "Подарки"
        case .appearance: return "Оформление"
        case .chats: return "Чаты"
        }
    }
}

private struct MechagramSettingsRow {
    enum Kind {
        /// Whom the profile shows: a photo, a name and a line under it.
        case profile(peer: EnginePeer?, subtitle: String)
        case link(value: String)
        case toggle(isOn: Bool, update: (Bool) -> Void)
        case choice(isSelected: Bool)
        case button(isDestructive: Bool)
    }

    let title: String
    var icon: UIImage?
    var kind: Kind
    var valueFont: UIFont?
    /// The colour a row sets, shown as a dot.
    var color: UIColor?
    /// What a long press offers.
    var reset: (() -> Void)?
    var action: () -> Void = {}
}

private struct MechagramSettingsSection {
    var header: String?
    var footer: String?
    let rows: [MechagramSettingsRow]
}

private enum MechagramSettingsIcons {
    static func make(_ name: String, _ color: UInt32) -> UIImage? {
        return renderSettingsIcon(name: "Item List/Icons/" + name, backgroundColors: [UIColor(rgb: color)])
    }

    static let avatar = make("Profile", 0xff453a)
    static let background = make("Photo", 0x32ade6)
    static let name = make("Status", 0x0a84ff)
    static let music = make("Play", 0xff4f9a)
    static let balance = make("Gram", 0x0a84ff)
    static let gifts = make("Gift", 0xff9f0a)
    static let appearance = make("Appearance", 0xaf52de)
    static let chats = make("Chat", 0x34c759)
}

private final class MechagramProfileCell: UITableViewCell {
    private let avatarNode = AvatarNode(font: avatarPlaceholderFont(size: 24.0))
    private let nameLabel = UILabel()
    private let subtitleLabel = UILabel()

    init() {
        super.init(style: .default, reuseIdentifier: nil)
        self.avatarNode.isUserInteractionEnabled = false
        self.contentView.addSubview(self.avatarNode.view)
        self.nameLabel.font = Font.semibold(20.0)
        self.subtitleLabel.font = Font.regular(15.0)
        self.contentView.addSubview(self.nameLabel)
        self.contentView.addSubview(self.subtitleLabel)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(context: AccountContext, theme: PresentationTheme, peer: EnginePeer?, title: String, subtitle: String) {
        self.nameLabel.text = title
        self.nameLabel.textColor = theme.list.itemPrimaryTextColor
        self.subtitleLabel.text = subtitle
        self.subtitleLabel.textColor = theme.list.itemSecondaryTextColor
        if let peer {
            self.avatarNode.setPeer(context: context, theme: theme, peer: peer, displayDimensions: CGSize(width: 60.0, height: 60.0))
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let bounds = self.contentView.bounds
        self.avatarNode.frame = CGRect(x: 16.0, y: floor((bounds.height - 60.0) / 2.0), width: 60.0, height: 60.0)
        let textWidth = max(1.0, bounds.width - 90.0 - 8.0)
        self.nameLabel.frame = CGRect(x: 90.0, y: floor(bounds.height / 2.0) - 24.0, width: textWidth, height: 25.0)
        self.subtitleLabel.frame = CGRect(x: 90.0, y: floor(bounds.height / 2.0) + 3.0, width: textWidth, height: 20.0)
    }
}

private final class MechagramVisualController: ViewController, UITableViewDataSource, UITableViewDelegate, UIDocumentPickerDelegate, UIColorPickerViewControllerDelegate {
    private let context: AccountContext
    private let page: MechagramSettingsPage
    private let table = UITableView(frame: .zero, style: .insetGrouped)
    private var sections: [MechagramSettingsSection] = []
    private var style: MechagramVisualProfile
    private let presentationDisposable = MetaDisposable()
    private var applyingColor: ((String) -> Void)?
    private var peerValue: Int64 { return self.context.account.peerId.toInt64() }
    private var importingFont = false
    private var importingBanner = false
    private let resolveDisposable = MetaDisposable()
    private let peerDisposable = MetaDisposable()
    private var ownPeer: EnginePeer?
    private var personaId: EnginePeer.Id?
    private var personaPeer: EnginePeer?
    private var styleObserver: NSObjectProtocol?
    private var fontNames: [String] { return ["Системный", "Скруглённый", "С засечками", "Моноширинный"] + Font.importedFontNames }
    private var fontValues: [String] { return ["system", "rounded", "serif", "monospace"] + Font.importedFontNames.map { "custom:" + $0 } }

    init(context: AccountContext, page: MechagramSettingsPage) {
        self.context = context
        self.page = page
        self.style = MechagramVisualProfile.load(peerId: context.account.peerId.toInt64())
        let data = context.sharedContext.currentPresentationData.with { $0 }
        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: data))
        self.navigationItem.title = page.title
        self.navigationItem.backBarButtonItem = UIBarButtonItem(title: data.strings.Common_Back, style: .plain, target: nil, action: nil)
        self.presentationDisposable.set((context.sharedContext.presentationData |> deliverOnMainQueue).start(next: { [weak self] data in
            guard let self else { return }
            if self.isViewLoaded { self.displayNode.backgroundColor = data.theme.list.blocksBackgroundColor }
            self.reload()
        }))
        // Another page of these settings changed something this one shows.
        self.styleObserver = NotificationCenter.default.addObserver(forName: Notification.Name("MechagramVisualStyleChanged"), object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.style = MechagramVisualProfile.load(peerId: self.peerValue)
            self.loadPeers()
            self.reload()
        }
        self.loadPeers()
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit {
        if let styleObserver = self.styleObserver { NotificationCenter.default.removeObserver(styleObserver) }
        self.presentationDisposable.dispose()
        self.resolveDisposable.dispose()
        self.peerDisposable.dispose()
    }

    /// The account's peer and whom the profile shows instead.
    private func loadPeers() {
        let personaId = mechagramMirrorPeer(accountPeerId: self.context.account.peerId)?.id
        guard self.ownPeer == nil || self.personaId != personaId else { return }
        self.personaId = personaId
        self.personaPeer = nil
        let accountPeerId = self.context.account.peerId
        self.peerDisposable.set((self.context.engine.data.get(
            TelegramEngine.EngineData.Item.Peer.Peer(id: accountPeerId),
            TelegramEngine.EngineData.Item.Peer.Peer(id: personaId ?? accountPeerId)
        )
        |> deliverOnMainQueue).start(next: { [weak self] ownPeer, personaPeer in
            guard let self else { return }
            self.ownPeer = ownPeer
            self.personaPeer = personaId == nil ? nil : personaPeer
            self.reload()
        }))
    }

    override func loadDisplayNode() {
        self.displayNode = ASDisplayNode()
        self.displayNode.backgroundColor = self.context.sharedContext.currentPresentationData.with { $0 }.theme.list.blocksBackgroundColor
        self.table.contentInsetAdjustmentBehavior = .never
        self.table.backgroundColor = .clear
        self.table.dataSource = self
        self.table.delegate = self
        self.displayNode.view.addSubview(self.table)
        self.displayNodeDidLoad()
    }

    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        let navigationBarHeight = self.navigationLayout(layout: layout).navigationFrame.maxY
        self.table.frame = CGRect(x: layout.safeInsets.left, y: navigationBarHeight, width: max(0, layout.size.width - layout.safeInsets.left - layout.safeInsets.right), height: max(0, layout.size.height - navigationBarHeight))
        self.table.contentInset = UIEdgeInsets(top: 0, left: 0, bottom: layout.intrinsicInsets.bottom, right: 0)
        self.table.scrollIndicatorInsets = self.table.contentInset
    }

    private func save() {
        self.style.save(peerId: self.peerValue)
        self.reload()
    }

    private func reload() {
        self.sections = self.makeSections()
        self.table.reloadData()
    }

    private func open(_ page: MechagramSettingsPage) {
        self.push(MechagramVisualController(context: self.context, page: page))
    }

    /// Tells the open profile and settings that a value kept outside the profile's style has changed.
    private func changed() {
        NotificationCenter.default.post(name: Notification.Name("MechagramVisualStyleChanged"), object: nil)
    }

    // MARK: Pages

    private func makeSections() -> [MechagramSettingsSection] {
        switch self.page {
        case .root: return self.rootSections()
        case .persona: return self.personaSections()
        case .avatar: return self.avatarSections()
        case .background: return self.backgroundSections()
        case .name: return self.nameSections()
        case .music: return self.musicSections()
        case .balances: return self.balanceSections()
        case .gifts: return self.giftSections()
        case .appearance: return self.appearanceSections()
        case .chats: return self.chatSections()
        }
    }

    private func link(_ title: String, icon: UIImage? = nil, value: String = "", color: UIColor? = nil, reset: (() -> Void)? = nil, action: @escaping () -> Void) -> MechagramSettingsRow {
        return MechagramSettingsRow(title: title, icon: icon, kind: .link(value: value), color: color, reset: reset, action: action)
    }

    /// A switch kept in the defaults, on or off until first touched as `defaultValue` says.
    private func setting(_ title: String, key: String, defaultValue: Bool) -> MechagramSettingsRow {
        return MechagramSettingsRow(title: title, kind: .toggle(isOn: UserDefaults.standard.object(forKey: key) as? Bool ?? defaultValue, update: { [weak self] value in
            UserDefaults.standard.set(value, forKey: key)
            self?.changed()
        }))
    }

    private func profileRow(action: @escaping () -> Void) -> MechagramSettingsRow {
        let strings = self.context.sharedContext.currentPresentationData.with { $0 }
        let peer = self.personaPeer ?? self.ownPeer.map(mechagramVisualProfilePeer)
        let title = peer?.displayTitle(strings: strings.strings, displayOrder: strings.nameDisplayOrder) ?? ""
        var subtitle = self.personaPeer == nil ? "Твой профиль" : "Чужой профиль"
        if let username = peer?.addressName, !username.isEmpty {
            subtitle += " • @" + username
        }
        return MechagramSettingsRow(title: title, kind: .profile(peer: peer, subtitle: subtitle), action: action)
    }

    private func rootSections() -> [MechagramSettingsSection] {
        return [
            MechagramSettingsSection(footer: "Нажми, чтобы показывать вместо своего профиля чужой. Всё, что меняется в Visualgram, видишь только ты.", rows: [
                self.profileRow(action: { [weak self] in self?.open(.persona) })
            ]),
            MechagramSettingsSection(header: "Профиль", rows: [
                self.link("Аватар", icon: MechagramSettingsIcons.avatar, value: self.frameTitle, action: { [weak self] in self?.open(.avatar) }),
                self.link("Баннер и фон", icon: MechagramSettingsIcons.background, value: MechagramBanner.title(style: self.style.visibleBanner) ?? "", action: { [weak self] in self?.open(.background) }),
                self.link("Имя и номер", icon: MechagramSettingsIcons.name, value: self.style.collectibleUsername.isEmpty ? "" : "@\(self.style.collectibleUsername)", action: { [weak self] in self?.open(.name) }),
                self.link("Музыка", icon: MechagramSettingsIcons.music, value: self.musicPatternTitle, action: { [weak self] in self?.open(.music) })
            ]),
            MechagramSettingsSection(header: "Кошелёк", rows: [
                self.link("Баланс и рейтинг", icon: MechagramSettingsIcons.balance, action: { [weak self] in self?.open(.balances) }),
                self.link("Подарки", icon: MechagramSettingsIcons.gifts, action: { [weak self] in self?.open(.gifts) })
            ]),
            MechagramSettingsSection(header: "Приложение", rows: [
                self.link("Оформление", icon: MechagramSettingsIcons.appearance, action: { [weak self] in self?.open(.appearance) }),
                self.link("Чаты", icon: MechagramSettingsIcons.chats, action: { [weak self] in self?.open(.chats) })
            ]),
            MechagramSettingsSection(footer: "Чтобы вернуть скрытый пункт, удерживай строку «Оформление» в настройках Telegram.", rows: [
                MechagramSettingsRow(title: "Скрыть пункт Visualgram", kind: .button(isDestructive: false), action: { [weak self] in
                    mechagramHideSettingsSessionOnly = true
                    UserDefaults.standard.removeObject(forKey: "mechagram.hideSettings.v1")
                    self?.changed()
                    let _ = self?.navigationController?.popViewController(animated: true)
                }),
                MechagramSettingsRow(title: "Сбросить профиль", kind: .button(isDestructive: true), action: { [weak self] in self?.resetProfile() })
            ])
        ]
    }

    private func personaSections() -> [MechagramSettingsSection] {
        var rows = [
            self.link("Найти по @username", action: { [weak self] in
                self?.edit("Чужой профиль", value: "", placeholder: "Например, durov", validate: MechagramVisualProfile.normalizedUsername) { [weak self] name in
                    if name.isEmpty { self?.setMirror(nil) } else { self?.resolveMirror(name) }
                }
            }),
            self.link("Выбрать из чатов и контактов", action: { [weak self] in self?.pickMirror() })
        ]
        if self.personaId != nil {
            rows.append(MechagramSettingsRow(title: "Вернуть мой профиль", kind: .button(isDestructive: true), action: { [weak self] in self?.setMirror(nil) }))
        }
        return [
            MechagramSettingsSection(header: "Сейчас показывается", rows: [self.profileRow(action: {})]),
            MechagramSettingsSection(footer: "В настройках и в «Моём профиле» будут имя, фото, подарки, музыка и канал этого человека, как будто это твой профиль. Баланс Gram показывается твой, из Visualgram.\n\nЭто видишь только ты. Пишешь и звонишь ты по-прежнему от себя, а кнопка «Изм.» в настройках меняет твой настоящий профиль.", rows: rows)
        ]
    }

    private var frameTitle: String {
        return ["none": "", "ring": "Обод", "beads": "Бусины", "gem": "Камень", "sparks": "Искры"][self.style.framePreset] ?? MechagramFrameArt.title(preset: self.style.framePreset) ?? ""
    }

    private func avatarSections() -> [MechagramSettingsSection] {
        let shapes = ["circle", "rounded", "square", "hex"]
        let shapeNames = ["Круг", "Скруглённый", "Квадрат", "Шестиугольник"]
        return [
            MechagramSettingsSection(rows: [self.enabledRow]),
            MechagramSettingsSection(header: "Рамка", footer: "Форма и цвет действуют на простые рамки. Удерживай цвет, чтобы сбросить его.", rows: [
                self.link("Анимированные рамки", value: MechagramFrameArt.title(preset: self.style.framePreset) ?? "", action: { [weak self] in
                    guard let self else { return }
                    self.push(MechagramDecorationPicker(context: self.context, kind: .frames, peer: self.personaPeer ?? self.ownPeer, selected: self.style.framePreset == "none" ? "" : self.style.framePreset, apply: { [weak self] value in
                        self?.style.framePreset = value.isEmpty ? "none" : value
                        self?.save()
                    }))
                }),
                self.link("Простые рамки", value: MechagramFrameArt.title(preset: self.style.framePreset) == nil ? self.frameTitle : "", action: { [weak self] in
                    self?.choices("Рамка", values: ["Обод", "Бусины", "Камень", "Искры", "Нет"]) { [weak self] index in
                        self?.style.framePreset = ["ring", "beads", "gem", "sparks", "none"][index]
                        self?.save()
                    }
                }),
                self.link("Форма", value: shapes.firstIndex(of: self.style.frameShape).map { shapeNames[$0] } ?? "", action: { [weak self] in
                    self?.choices("Форма рамки", values: shapeNames) { [weak self] index in
                        self?.style.frameShape = shapes[index]
                        self?.save()
                    }
                }),
                self.link("Цвет", color: self.color(self.style.frameColor), reset: { [weak self] in
                    self?.style.frameColor = "FF453A"
                    self?.save()
                }, action: { [weak self] in
                    guard let self else { return }
                    self.pickColor("Цвет рамки", value: self.style.frameColor) { [weak self] value in
                        self?.style.frameColor = value
                        self?.save()
                    }
                }),
                self.link("Значок", value: self.style.decoration, action: { [weak self] in
                    guard let self else { return }
                    self.edit("Значок на аватаре", value: self.style.decoration, placeholder: "До 4 символов, например 🎀 или 💎", validate: { $0.count <= 4 ? $0 : nil }) { [weak self] value in
                        self?.style.decoration = value
                        self?.save()
                    }
                })
            ])
        ]
    }

    private func backgroundSections() -> [MechagramSettingsSection] {
        return [
            MechagramSettingsSection(rows: [self.enabledRow]),
            MechagramSettingsSection(header: "Баннер", footer: "Баннер занимает верх профиля, за аватаром.", rows: [
                self.link("Баннер", value: MechagramBanner.title(style: self.style.visibleBanner) ?? "Нет", action: { [weak self] in
                    guard let self else { return }
                    self.push(MechagramDecorationPicker(context: self.context, kind: .banners, peer: nil, selected: self.style.visibleBanner ?? "", apply: { [weak self] value in
                        guard let self else { return }
                        if value == "image" {
                            // After the grid has gone, so that the file picker has a screen to come up on.
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.pickImage(banner: true) }
                        } else {
                            self.style.bannerStyle = value.isEmpty ? nil : value
                            self.save()
                        }
                    }))
                })
            ]),
            MechagramSettingsSection(header: "Фон", footer: "Обои заполняют весь экран профиля. Удерживай цвет, чтобы сбросить его.", rows: [
                self.link("Обои", value: self.style.backgroundImage.isEmpty ? "Нет" : "Своя картинка", action: { [weak self] in
                    self?.choices("Обои профиля", values: ["Выбрать картинку из Файлов", "Убрать"]) { [weak self] index in
                        guard let self else { return }
                        if index == 1 {
                            self.style.backgroundImage = ""
                            self.save()
                        } else {
                            self.pickImage(banner: false)
                        }
                    }
                }),
                self.link("Цвет", value: self.style.profileColor.isEmpty ? "Обычный" : "", color: self.color(self.style.profileColor), reset: { [weak self] in
                    self?.style.profileColor = ""
                    self?.save()
                }, action: { [weak self] in
                    guard let self else { return }
                    self.pickColor("Цвет фона профиля", value: self.style.profileColor) { [weak self] value in
                        self?.style.profileColor = value
                        self?.save()
                    }
                })
            ])
        ]
    }

    private func nameSections() -> [MechagramSettingsSection] {
        var font = self.link("Шрифт имени", value: self.fontName(self.style.nicknameFont), action: { [weak self] in
            guard let self else { return }
            self.choices("Шрифт имени", values: self.fontNames) { [weak self] index in
                guard let self else { return }
                self.style.nicknameFont = self.fontValues[index]
                self.save()
            }
        })
        let design: UIFontDescriptor.SystemDesign = self.style.nicknameFont == "serif" ? .serif : (self.style.nicknameFont == "monospace" ? .monospaced : (self.style.nicknameFont == "rounded" ? .rounded : .default))
        if self.style.nicknameFont.hasPrefix("custom:") {
            font.valueFont = Font.importedFont(name: String(self.style.nicknameFont.dropFirst(7)), size: 17)
        } else {
            font.valueFont = UIFont.systemFont(ofSize: 17).fontDescriptor.withDesign(design).map { UIFont(descriptor: $0, size: 17) }
        }
        return [
            MechagramSettingsSection(rows: [self.enabledRow]),
            MechagramSettingsSection(header: "Мой профиль", footer: "Меняется только вид твоего профиля. Номер входа, юзернейм на Fragment и галочка у Telegram остаются прежними.", rows: [
                self.link("Номер +888", value: self.style.anonymousPhone.isEmpty ? "Нет" : "+\(self.style.anonymousPhone)", action: { [weak self] in
                    guard let self else { return }
                    self.edit("Анонимный номер", value: self.style.anonymousPhone, placeholder: "+888 и от 7 до 15 цифр", validate: MechagramVisualProfile.normalizedPhone) { [weak self] value in
                        self?.style.anonymousPhone = value
                        self?.save()
                    }
                }),
                self.link("NFT-юзернейм", value: self.style.collectibleUsername.isEmpty ? "Нет" : "@\(self.style.collectibleUsername)", action: { [weak self] in
                    guard let self else { return }
                    self.edit("NFT-юзернейм", value: self.style.collectibleUsername, placeholder: "От 1 до 32 латинских букв, цифр и _; первая — буква", validate: MechagramVisualProfile.normalizedUsername) { [weak self] value in
                        self?.style.collectibleUsername = value
                        self?.save()
                    }
                }),
                MechagramSettingsRow(title: "Галочка", kind: .toggle(isOn: self.style.verified, update: { [weak self] value in
                    self?.style.verified = value
                    self?.save()
                })),
                self.setting("Скрывать номер в настройках", key: "exteraPort.hideOwnPhoneNumber", defaultValue: false)
            ]),
            MechagramSettingsSection(header: "Шрифт", rows: [font, self.importFontRow])
        ]
    }

    private static let musicPatterns: [(id: String, title: String)] = [("pawprint.fill", "Лапки"), ("music.note", "Ноты"), ("heart.fill", "Сердечки"), ("star.fill", "Звёзды"), ("flame.fill", "Огонь"), ("", "Без узора")]

    private var musicPatternTitle: String {
        let pattern = mechagramMusicPattern()
        return MechagramVisualController.musicPatterns.first(where: { $0.id == pattern })?.title ?? ""
    }

    private func musicSections() -> [MechagramSettingsSection] {
        let selected = mechagramMusicPattern()
        return [
            MechagramSettingsSection(header: "Узор карточки", footer: "Цвет карточки берётся с обложки трека. Без обложки карточка обычная.", rows: MechagramVisualController.musicPatterns.map { pattern in
                return MechagramSettingsRow(title: pattern.title, kind: .choice(isSelected: pattern.id == selected), action: { [weak self] in
                    UserDefaults.standard.set(pattern.id, forKey: "mechagram.visual.musicPattern")
                    self?.changed()
                })
            })
        ]
    }

    private func balanceSections() -> [MechagramSettingsSection] {
        let defaults = UserDefaults.standard
        // One Gram value for the profile, the wallet and the settings. A profile's own value, from older versions, still wins.
        let ownGramKey = "mechagram.visual.gram.\(self.peerValue)"
        let gram = defaults.string(forKey: ownGramKey) ?? defaults.string(forKey: "mechagram.visualTON") ?? ""
        let stars = defaults.string(forKey: "mechagram.visualStars") ?? ""
        let ratingRows = [("level", "Уровень", Int64(1000)), ("stars", "Баллы", Int64(1_000_000_000_000_000)), ("next", "Баллы до следующего уровня", Int64(1_000_000_000_000_000))].map { id, title, maximum -> MechagramSettingsRow in
            let key = "mechagram.visual.rating.\(self.peerValue)." + id
            let value = defaults.string(forKey: key) ?? ""
            return self.link(title, value: value.isEmpty ? "Настоящие" : value, action: { [weak self] in
                self?.edit(title, value: value, placeholder: "Целое число от 0 до \(maximum)", validate: { MechagramVisualProfile.normalizedRatingNumber($0, maximum: maximum) }) { [weak self] value in
                    if value.isEmpty { defaults.removeObject(forKey: key) } else { defaults.set(value, forKey: key) }
                    self?.changed()
                }
            })
        }
        func store(_ value: String, key: String) {
            if value.isEmpty {
                defaults.removeObject(forKey: key)
            } else {
                defaults.set(value, forKey: key)
                defaults.set(true, forKey: "mechagram.visualBalances")
            }
        }
        return [
            MechagramSettingsSection(header: "Баланс", footer: "Показывается в профиле, в карточке кошелька и в настройках. Настоящие покупки и переводы идут с настоящего баланса.", rows: [
                self.setting("Показывать свой баланс", key: "mechagram.visualBalances", defaultValue: true),
                self.link("Gram", value: gram.isEmpty ? "Настоящий" : gram, action: { [weak self] in
                    self?.edit("Баланс Gram", value: gram, placeholder: "От 0 до 1 000 000 000", validate: MechagramVisualProfile.normalizedGram) { [weak self] value in
                        defaults.removeObject(forKey: ownGramKey)
                        store(value, key: "mechagram.visualTON")
                        self?.changed()
                    }
                }),
                self.link("Звёзды", value: stars.isEmpty ? "Настоящие" : stars, action: { [weak self] in
                    self?.edit("Баланс звёзд", value: stars, placeholder: "Целое число до 1 000 000 000 000", validate: { MechagramVisualProfile.normalizedRatingNumber($0, maximum: 1_000_000_000_000) }) { [weak self] value in
                        store(value, key: "mechagram.visualStars")
                        self?.changed()
                    }
                })
            ]),
            MechagramSettingsSection(header: "Рейтинг", footer: "Баллы видны, когда задан уровень.", rows: ratingRows)
        ]
    }

    private func giftSections() -> [MechagramSettingsSection] {
        return [
            MechagramSettingsSection(footer: "Подарки и действия с ними — копии Visualgram. Настоящие покупки идут с настоящего баланса.", rows: [
                self.setting("Локальные подарки", key: "mechagram.visualGifts", defaultValue: true),
                MechagramSettingsRow(title: "Отправлять без подтверждения", kind: .toggle(isOn: mechagramSkipGiftConfirmation(), update: { mechagramSetSkipGiftConfirmation($0) }))
            ])
        ]
    }

    private func appearanceSections() -> [MechagramSettingsSection] {
        let accent = UserDefaults.standard.string(forKey: "mechagram.visual.accent") ?? ""
        return [
            MechagramSettingsSection(header: "Цвет и тема", footer: "Удерживай цвет, чтобы сбросить его.", rows: [
                self.link("Цвет приложения", value: accent.isEmpty ? "Обычный" : "", color: self.color(accent), reset: { [weak self] in self?.applyAccent("") }, action: { [weak self] in
                    self?.pickColor("Цвет приложения", value: accent.isEmpty ? "FF453A" : accent, apply: { [weak self] value in self?.applyAccent(value) })
                }),
                self.link("Тема", action: { [weak self] in self?.chooseTheme() }),
                self.link("Фон чатов и оформление", action: { [weak self] in
                    guard let self else { return }
                    self.push(themeSettingsController(context: self.context))
                })
            ]),
            MechagramSettingsSection(header: "Шрифт", footer: "После смены шрифта перезапусти приложение, чтобы он появился на всех экранах.", rows: [
                self.link("Шрифт приложения", value: self.fontName(UserDefaults.standard.string(forKey: "mechagram.visual.font.app") ?? "system"), action: { [weak self] in
                    guard let self else { return }
                    self.choices("Шрифт приложения", values: self.fontNames) { [weak self] index in
                        guard let self else { return }
                        UserDefaults.standard.set(self.fontValues[index], forKey: "mechagram.visual.font.app")
                        self.save()
                    }
                }),
                self.importFontRow
            ])
        ]
    }

    private func chatSections() -> [MechagramSettingsSection] {
        return [
            MechagramSettingsSection(header: "Сообщения", rows: [
                self.setting("Сохранять удалённые", key: "mechagram.keepDeleted", defaultValue: true),
                self.setting("Данные сообщения", key: "exteraPort.showMessageDetails", defaultValue: true),
                self.setting("Секунды во времени", key: "exteraPort.messageSeconds", defaultValue: false)
            ]),
            MechagramSettingsSection(header: "Список чатов", footer: "Некоторые параметры заработают после перезапуска. Они действуют для всех аккаунтов.", rows: [
                self.setting("Скрывать истории", key: "exteraPort.hideStories", defaultValue: false),
                self.setting("Полные числа вместо K и M", key: "exteraPort.fullCounts", defaultValue: false)
            ])
        ]
    }

    private var enabledRow: MechagramSettingsRow {
        return MechagramSettingsRow(title: "Показывать моё оформление", kind: .toggle(isOn: self.style.enabled, update: { [weak self] value in
            self?.style.enabled = value
            self?.save()
        }))
    }

    private var importFontRow: MechagramSettingsRow {
        return MechagramSettingsRow(title: "Добавить шрифт TTF или OTF", kind: .button(isDestructive: false), action: { [weak self] in
            guard let self else { return }
            self.importingFont = true
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data], asCopy: true)
            picker.delegate = self
            self.show(picker)
        })
    }

    private func color(_ hex: String) -> UIColor? {
        return MechagramVisualProfile.normalizedColor(hex).flatMap { UInt32($0, radix: 16) }.map { UIColor(rgb: $0) }
    }

    private func chooseTheme() {
        self.choices("Тема", values: ["Светлая", "Тёмная", "Тонированная тёмная"]) { [weak self] index in
            guard let self else { return }
            let reference: PresentationBuiltinThemeReference = index == 0 ? .day : (index == 1 ? .night : .nightAccent)
            let _ = updatePresentationThemeSettingsInteractively(accountManager: self.context.sharedContext.accountManager, { current in
                var automatic = current.automaticThemeSwitchSetting
                automatic.force = index != 0
                if index != 0 { automatic.theme = .builtin(reference) }
                return current.withUpdatedTheme(.builtin(reference)).withUpdatedAutomaticThemeSwitchSetting(automatic)
            }).startStandalone()
        }
    }

    // MARK: Table

    func numberOfSections(in tableView: UITableView) -> Int { return self.sections.count }
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { return self.sections[section].rows.count }
    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? { return self.sections[section].header }
    func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? { return self.sections[section].footer }

    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        if case .profile = self.sections[indexPath.section].rows[indexPath.row].kind { return 88.0 }
        return 50.0
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let row = self.sections[indexPath.section].rows[indexPath.row]
        let theme = self.context.sharedContext.currentPresentationData.with { $0 }.theme
        if case let .profile(peer, subtitle) = row.kind {
            let cell = MechagramProfileCell()
            cell.backgroundColor = theme.list.itemBlocksBackgroundColor
            cell.update(context: self.context, theme: theme, peer: peer, title: row.title, subtitle: subtitle)
            if self.page == .root { cell.accessoryType = .disclosureIndicator } else { cell.selectionStyle = .none }
            return cell
        }
        let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
        cell.backgroundColor = theme.list.itemBlocksBackgroundColor
        cell.imageView?.image = row.icon
        cell.textLabel?.text = row.title
        cell.textLabel?.textColor = theme.list.itemPrimaryTextColor
        cell.textLabel?.font = Font.regular(17)
        cell.detailTextLabel?.textColor = theme.list.itemSecondaryTextColor
        cell.detailTextLabel?.font = row.valueFont ?? Font.regular(17)
        switch row.kind {
        case .profile:
            break
        case let .link(value):
            cell.detailTextLabel?.text = value
            if let color = row.color {
                // The dot takes the arrow's place.
                let dot = UIView(frame: CGRect(x: 0.0, y: 0.0, width: 26.0, height: 26.0))
                dot.backgroundColor = color
                dot.layer.cornerRadius = 13.0
                dot.layer.borderWidth = 1.0
                dot.layer.borderColor = theme.list.itemBlocksSeparatorColor.cgColor
                cell.accessoryView = dot
            } else {
                cell.accessoryType = .disclosureIndicator
            }
        case let .toggle(isOn, _):
            let control = UISwitch()
            control.isOn = isOn
            control.onTintColor = theme.list.itemSwitchColors.contentColor
            control.tag = indexPath.section * 1000 + indexPath.row
            control.accessibilityLabel = row.title
            control.addTarget(self, action: #selector(self.toggle(_:)), for: .valueChanged)
            cell.accessoryView = control
            cell.selectionStyle = .none
        case let .choice(isSelected):
            cell.accessoryType = isSelected ? .checkmark : .none
            cell.tintColor = theme.list.itemAccentColor
        case let .button(isDestructive):
            cell.textLabel?.textColor = isDestructive ? theme.list.itemDestructiveColor : theme.list.itemAccentColor
        }
        return cell
    }

    @objc private func toggle(_ sender: UISwitch) {
        let section = sender.tag / 1000
        let row = sender.tag % 1000
        guard self.sections.indices.contains(section), self.sections[section].rows.indices.contains(row), case let .toggle(_, update) = self.sections[section].rows[row].kind else { return }
        let value = sender.isOn
        // Once the switch has moved: the change rebuilds the rows.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { update(value) }
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        self.sections[indexPath.section].rows[indexPath.row].action()
    }

    func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        guard let reset = self.sections[indexPath.section].rows[indexPath.row].reset else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil, actionProvider: { _ in
            return UIMenu(children: [UIAction(title: "Сбросить цвет", image: UIImage(systemName: "arrow.counterclockwise")) { _ in reset() }])
        })
    }

    // MARK: Actions

    private func fontName(_ value: String) -> String { return value.hasPrefix("custom:") ? String(value.dropFirst(7)) : self.fontNames[self.fontValues.firstIndex(of: value) ?? 0] }

    private func pickColor(_ title: String, value: String, apply: @escaping (String) -> Void) {
        let picker = UIColorPickerViewController()
        picker.title = title
        picker.supportsAlpha = false
        if let rgb = UInt32(value, radix: 16) { picker.selectedColor = UIColor(red: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1) }
        picker.delegate = self
        self.applyingColor = apply
        self.show(picker)
    }

    func colorPickerViewControllerDidFinish(_ viewController: UIColorPickerViewController) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard viewController.selectedColor.getRed(&r, green: &g, blue: &b, alpha: &a) else { return }
        func channel(_ value: CGFloat) -> Int { return min(255, max(0, Int((value * 255).rounded()))) }
        self.applyingColor?(String(format: "%02X%02X%02X", channel(r), channel(g), channel(b)))
        self.applyingColor = nil
    }

    private func show(_ controller: UIViewController) {
        if let popover = controller.popoverPresentationController { popover.sourceView = self.table; popover.sourceRect = CGRect(x: self.table.bounds.midX, y: 80, width: 1, height: 1) }
        self.present(controller, animated: true)
    }

    private func choices(_ title: String, values: [String], select: @escaping (Int) -> Void) {
        let sheet = UIAlertController(title: title, message: nil, preferredStyle: .alert)
        for (index, value) in values.enumerated() { sheet.addAction(UIAlertAction(title: value, style: .default, handler: { _ in select(index) })) }
        sheet.addAction(UIAlertAction(title: "Отмена", style: .cancel))
        self.show(sheet)
    }

    private func edit(_ title: String, value: String, placeholder: String, validate: @escaping (String) -> String?, apply: @escaping (String) -> Void) {
        let alert = UIAlertController(title: title, message: nil, preferredStyle: .alert)
        alert.addTextField { field in field.text = value; field.placeholder = placeholder; field.autocorrectionType = .no; field.autocapitalizationType = .none }
        alert.addAction(UIAlertAction(title: "Отмена", style: .cancel))
        alert.addAction(UIAlertAction(title: "Убрать", style: .destructive, handler: { _ in apply("") }))
        alert.addAction(UIAlertAction(title: "Сохранить", style: .default, handler: { [weak self] _ in
            guard let normalized = validate(alert.textFields?.first?.text ?? "") else {
                let error = UIAlertController(title: "Проверьте значение", message: placeholder, preferredStyle: .alert)
                error.addAction(UIAlertAction(title: "OK", style: .default))
                self?.show(error)
                return
            }
            apply(normalized)
        }))
        self.show(alert)
    }

    private func pickImage(banner: Bool) {
        self.importingFont = false
        self.importingBanner = banner
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.image], asCopy: true)
        picker.delegate = self
        self.show(picker)
    }

    private func pickMirror() {
        let controller = self.context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: self.context, filter: [.onlyPrivateChats, .excludeSecretChats, .excludeSavedMessages, .doNotSearchMessages], title: "Чей профиль показывать?"))
        controller.peerSelected = { [weak self, weak controller] peer, _ in
            controller?.dismiss()
            self?.setMirror(peer)
        }
        self.push(controller)
    }

    private func resolveMirror(_ name: String) {
        self.resolveDisposable.set((self.context.engine.peers.resolvePeerByName(name: name, referrer: nil)
        |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self, case let .result(peer) = result else { return }
            if let peer {
                self.setMirror(peer)
            } else {
                let alert = UIAlertController(title: "Профиль не найден", message: "Проверьте имя @\(name) и интернет.", preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "OK", style: .default))
                self.show(alert)
            }
        }))
    }

    private func setMirror(_ peer: EnginePeer?) {
        if let peer {
            guard case .user = peer else {
                let alert = UIAlertController(title: "Это не человек", message: "Показывать вместо своего можно только профиль человека, не канал и не группу.", preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "OK", style: .default))
                self.show(alert)
                return
            }
        }
        mechagramSetMirrorPeer(accountPeerId: self.context.account.peerId, peer: peer.flatMap { peer in
            return peer.id == self.context.account.peerId ? nil : (id: peer.id, name: peer.compactDisplayTitle)
        })
    }

    private func applyAccent(_ value: String) {
        UserDefaults.standard.set(value, forKey: "mechagram.visual.accent")
        let rgb = UInt32(value, radix: 16)
        let _ = updatePresentationThemeSettingsInteractively(accountManager: self.context.sharedContext.accountManager, { current in
            var colors = current.themeSpecificAccentColors
            let bases: [PresentationBuiltinThemeReference] = [.dayClassic, .day, .night, .nightAccent]
            let indexes = Set(bases.map { PresentationThemeReference.builtin($0).index } + [current.theme.index, current.automaticThemeSwitchSetting.theme.index])
            for key in indexes {
                if let rgb { colors[key] = PresentationThemeAccentColor(index: 0, baseColor: .custom, accentColor: rgb) }
                else { colors.removeValue(forKey: key) }
            }
            return current.withUpdatedThemeSpecificAccentColors(colors)
        }).startStandalone()
        self.reload()
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        if self.importingFont {
            self.importingFont = false
            self.importFont(url)
            return
        }
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 2048, kCGImageSourceShouldCacheImmediately: true]
            guard ((attributes[.size] as? NSNumber)?.intValue ?? Int.max) <= 20_000_000,
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                  let data = UIImage(cgImage: thumbnail).jpegData(compressionQuality: 0.85) else { throw NSError(domain: "MechagramImage", code: 1) }
            let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("MechagramVisuals", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let banner = self.importingBanner
            let prefix = (banner ? "banner-" : "profile-") + String(self.peerValue)
            let previous = (banner ? self.style.bannerImagePath : self.style.backgroundImagePath).map { URL(fileURLWithPath: $0) }
            let destination = directory.appendingPathComponent("\(prefix)-\(UUID().uuidString).jpg")
            try data.write(to: destination, options: .atomic)
            if banner {
                self.style.bannerImage = destination.lastPathComponent
                self.style.bannerStyle = "image"
            } else {
                self.style.backgroundImage = destination.lastPathComponent
            }
            self.save()
            if let previous, previous.lastPathComponent.hasPrefix(prefix) { try? FileManager.default.removeItem(at: previous) }
        } catch {
            let alert = UIAlertController(title: "Не удалось открыть изображение", message: "Выберите JPG, PNG или HEIC размером до 20 МБ.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            self.show(alert)
        }
    }

    private func importFont(_ url: URL) {
        do {
            guard ["ttf", "otf"].contains(url.pathExtension.lowercased()) else { throw NSError(domain: "MechagramFont", code: 1) }
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            guard !data.isEmpty, data.count <= 20_000_000 else { throw NSError(domain: "MechagramFont", code: 2) }
            let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("MechagramFonts", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let destination = directory.appendingPathComponent(UUID().uuidString + "." + url.pathExtension.lowercased())
            try data.write(to: destination, options: .atomic)
            guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(destination as CFURL) as? [CTFontDescriptor], !descriptors.isEmpty else {
                try? FileManager.default.removeItem(at: destination)
                throw NSError(domain: "MechagramFont", code: 3)
            }
            var files = UserDefaults.standard.dictionary(forKey: "mechagram.font.files") as? [String: String] ?? [:]
            let names = descriptors.map { CTFontCopyPostScriptName(CTFontCreateWithFontDescriptor($0, 17, nil)) as String }
            for name in names { files[name] = destination.lastPathComponent }
            UserDefaults.standard.set(files, forKey: "mechagram.font.files")
            guard let name = names.first, Font.importedFont(name: name, size: 17) != nil else { throw NSError(domain: "MechagramFont", code: 4) }
            self.reload()
            self.choices("Применить «" + name + "»", values: ["К нику", "К интерфейсу", "К нику и интерфейсу"]) { [weak self] index in
                guard let self else { return }
                if index != 1 { self.style.nicknameFont = "custom:" + name }
                if index != 0 { UserDefaults.standard.set("custom:" + name, forKey: "mechagram.visual.font.app") }
                self.save()
            }
        } catch {
            let alert = UIAlertController(title: "Не удалось импортировать шрифт", message: "Выберите корректный файл TTF или OTF размером до 20 МБ.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            self.show(alert)
        }
    }

    private func resetProfile() {
        let sheet = UIAlertController(title: "Сбросить профиль?", message: "Вернутся твой профиль, номер, юзернейм, баланс Gram и рейтинг, уберутся галочка, рамка, баннер и фон. Цвет, тема и шрифт приложения останутся.", preferredStyle: .alert)
        sheet.addAction(UIAlertAction(title: "Отмена", style: .cancel))
        sheet.addAction(UIAlertAction(title: "Сбросить", style: .destructive, handler: { [weak self] _ in
            guard let self else { return }
            self.style = MechagramVisualProfile()
            let rating = "mechagram.visual.rating.\(self.peerValue)."
            for key in ["mechagram.visual.gram.\(self.peerValue)", "mechagram.visualTON", rating + "level", rating + "stars", rating + "next"] {
                UserDefaults.standard.removeObject(forKey: key)
            }
            mechagramSetMirrorPeer(accountPeerId: self.context.account.peerId, peer: nil)
            self.save()
        }))
        self.show(sheet)
    }
}
