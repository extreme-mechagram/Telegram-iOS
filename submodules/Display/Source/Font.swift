import Foundation
import UIKit
import CoreText

public struct Font {
    private static let importedFontLock = NSLock()
    private static var registeredFontPaths = Set<String>()

    public static var importedFontNames: [String] {
        return (UserDefaults.standard.dictionary(forKey: "mechagram.font.files") as? [String: String] ?? [:]).keys.sorted()
    }

    // Only the file name is trusted: iOS can move the app's container on an update.
    // Older versions stored the absolute path; its last component is the same name.
    private static func importedFontPath(_ stored: String) -> String? {
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("MechagramFonts", isDirectory: true).appendingPathComponent(URL(fileURLWithPath: stored).lastPathComponent).path
    }

    public static func importedFont(name: String, size: CGFloat) -> UIFont? {
        guard let stored = (UserDefaults.standard.dictionary(forKey: "mechagram.font.files") as? [String: String])?[name], let path = self.importedFontPath(stored), FileManager.default.fileExists(atPath: path) else { return nil }
        self.importedFontLock.lock()
        if !self.registeredFontPaths.contains(path) {
            _ = CTFontManagerRegisterFontsForURL(URL(fileURLWithPath: path) as CFURL, .process, nil)
            self.registeredFontPaths.insert(path)
        }
        self.importedFontLock.unlock()
        return UIFont(name: name, size: size)
    }

    private static func fontWeight(_ font: UIFont) -> CGFloat {
        let traits = CTFontCopyTraits(font as CTFont) as NSDictionary
        return CGFloat((traits[kCTFontWeightTrait] as? NSNumber)?.doubleValue ?? 0.0)
    }

    /// The chosen imported face for regular text. For other weights: the weight axis of a variable font, else the
    /// nearest imported face of the same family. A family imported as a single static face has only that one.
    private static func importedFont(name: String, size: CGFloat, weight: Weight) -> UIFont? {
        let files = UserDefaults.standard.dictionary(forKey: "mechagram.font.files") as? [String: String] ?? [:]
        guard let stored = files[name] else { return nil }
        let key = "imported_\(stored)_\(name)_\(files.count)_\(size)_\(weight.key)"
        if let cached = self.cache.get(key) { return cached }
        guard let base = self.importedFont(name: name, size: size) else { return nil }

        var result = base
        if weight.key != Weight.regular.key {
            if let variable = self.variableFont(base, size: size, weight: weight) {
                result = variable
            } else {
                let shape: UIFontDescriptor.SymbolicTraits = [.traitItalic, .traitCondensed, .traitExpanded]
                let baseShape = base.fontDescriptor.symbolicTraits.intersection(shape)
                let target = weight.weight.rawValue
                var distance = abs(self.fontWeight(base) - target)
                for other in files.keys.sorted() where other != name {
                    guard let font = self.importedFont(name: other, size: size), font.familyName == base.familyName, font.fontDescriptor.symbolicTraits.intersection(shape) == baseShape else { continue }
                    let otherDistance = abs(self.fontWeight(font) - target)
                    if otherDistance < distance {
                        distance = otherDistance
                        result = font
                    }
                }
            }
        }
        self.cache.set(result, key: key)
        return result
    }

    private static func variableFont(_ font: UIFont, size: CGFloat, weight: Weight) -> UIFont? {
        let weightAxis = 0x77676874 // 'wght'
        guard let axes = CTFontCopyVariationAxes(font as CTFont) as? [[String: Any]],
              let axis = axes.first(where: { ($0[kCTFontVariationAxisIdentifierKey as String] as? NSNumber)?.intValue == weightAxis }),
              let minimum = (axis[kCTFontVariationAxisMinimumValueKey as String] as? NSNumber)?.doubleValue,
              let maximum = (axis[kCTFontVariationAxisMaximumValueKey as String] as? NSNumber)?.doubleValue, minimum < maximum else { return nil }
        let value: Double
        switch weight {
        case .regular: value = 400.0
        case .thin: value = 100.0
        case .light: value = 300.0
        case .medium: value = 500.0
        case .semibold: value = 600.0
        case .bold: value = 700.0
        case .heavy: value = 800.0
        }
        // The font's other axes keep their values.
        var variation = (CTFontCopyVariation(font as CTFont) as? [NSNumber: NSNumber]) ?? [:]
        variation[NSNumber(value: weightAxis)] = NSNumber(value: min(maximum, max(minimum, value)))
        let descriptor = font.fontDescriptor.addingAttributes([UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): variation])
        return UIFont(descriptor: descriptor, size: size)
    }

    public enum Design {
        case regular
        case serif
        case monospace
        case round
        case camera
        
        var key: String {
            switch self {
            case .regular:
                return "regular"
            case .serif:
                return "serif"
            case .monospace:
                return "monospace"
            case .round:
                return "round"
            case .camera:
                return "camera"
            }
        }
    }
    
    public struct Traits: OptionSet {
        public var rawValue: Int32
        
        public init(rawValue: Int32) {
            self.rawValue = rawValue
        }
        
        public init() {
            self.rawValue = 0
        }
        
        public static let italic = Traits(rawValue: 1 << 0)
        public static let monospacedNumbers = Traits(rawValue: 1 << 1)
        public static let alternateDollarSign = Traits(rawValue: 1 << 2)
    }
    
    public enum Width {
        case standard
        case condensed
        case compressed
        case expanded
        
        @available(iOS 16.0, *)
        var width: UIFont.Width {
            switch self {
            case .standard:
                return .standard
            case .condensed:
                return .condensed
            case .compressed:
                return .compressed
            case .expanded:
                return .expanded
            }
        }
        
        var key: String {
            switch self {
            case .standard:
                return "standard"
            case .condensed:
                return "condensed"
            case .compressed:
                return "compressed"
            case .expanded:
                return "expanded"
            }
        }
    }
    
    public enum Weight {
        case regular
        case thin
        case light
        case medium
        case semibold
        case bold
        case heavy
        
        var isBold: Bool {
            switch self {
                case .medium, .semibold, .bold, .heavy:
                    return true
                default:
                    return false
            }
        }
        
        var weight: UIFont.Weight {
            switch self {
                case .thin:
                    return .thin
                case .light:
                    return .light
                case .medium:
                    return .medium
                case .semibold:
                    return .semibold
                case .bold:
                    return .bold
                case .heavy:
                    return .heavy
                default:
                    return .regular
            }
        }
        
        var key: String {
            switch self {
            case .regular:
                return "regular"
            case .thin:
                return "thin"
            case .light:
                return "light"
            case .medium:
                return "medium"
            case .semibold:
                return "semibold"
            case .bold:
                return "bold"
            case .heavy:
                return "heavy"
            }
        }
    }
    
    private final class Cache {
        private var lock: pthread_rwlock_t
        private var fonts: [String: UIFont] = [:]
        
        init() {
            self.lock = pthread_rwlock_t()
            let status = pthread_rwlock_init(&self.lock, nil)
            assert(status == 0)
        }
        
        func get(_ key: String) -> UIFont? {
            let font: UIFont?
            pthread_rwlock_rdlock(&self.lock)
            font = self.fonts[key]
            pthread_rwlock_unlock(&self.lock)
            return font
        }
        
        func set(_ font: UIFont, key: String) {
            pthread_rwlock_wrlock(&self.lock)
            self.fonts[key] = font
            pthread_rwlock_unlock(&self.lock)
        }
    }

    private static let cache = Cache()
    
    private static func mechagramDesign(_ design: Design) -> Design {
        guard design == .regular else { return design }
        switch UserDefaults.standard.string(forKey: "mechagram.visual.font.app") {
        case "rounded": return .round
        case "serif": return .serif
        case "monospace": return .monospace
        default: return design
        }
    }

    public static func with(size: CGFloat, design: Design = .regular, weight: Weight = .regular, width: Width = .standard, traits: Traits = []) -> UIFont {
        if design == .regular, let selected = UserDefaults.standard.string(forKey: "mechagram.visual.font.app"), selected.hasPrefix("custom:"), let font = self.importedFont(name: String(selected.dropFirst(7)), size: size, weight: weight) {
            if traits.contains(.italic), let descriptor = font.fontDescriptor.withSymbolicTraits(.traitItalic) { return UIFont(descriptor: descriptor, size: size) }
            return font
        }
        let design = self.mechagramDesign(design)
        let key = "\(size)_\(design.key)_\(weight.key)_\(width.key)_\(traits.rawValue)"
        
        if let cachedFont = self.cache.get(key) {
            return cachedFont
        }
        if #available(iOS 13.0, *), design != .camera {
            let descriptor: UIFontDescriptor
            if #available(iOS 14.0, *) {
                descriptor = UIFont.systemFont(ofSize: size).fontDescriptor
            } else {
                descriptor = UIFont.systemFont(ofSize: size, weight: weight.weight).fontDescriptor
            }

            var symbolicTraits = descriptor.symbolicTraits
            if traits.contains(.italic) {
                symbolicTraits.insert(.traitItalic)
            }
            var updatedDescriptor: UIFontDescriptor? = descriptor.withSymbolicTraits(symbolicTraits)
            var featureSettings: [[String: Any]] = []
            if traits.contains(.monospacedNumbers) {
                featureSettings.append([
                    UIFontDescriptor.FeatureKey.type.rawValue: kNumberSpacingType,
                    UIFontDescriptor.FeatureKey.selector.rawValue: kMonospacedNumbersSelector
                ])
            }
            if traits.contains(.alternateDollarSign) {
                featureSettings.append([
                    kCTFontOpenTypeFeatureTag as String: "cv09",
                    kCTFontOpenTypeFeatureValue as String: 1
                ])
            }
            if !featureSettings.isEmpty {
                updatedDescriptor = updatedDescriptor?.addingAttributes([
                    UIFontDescriptor.AttributeName.featureSettings: featureSettings
                ])
            }
            switch design {
                case .serif:
                    updatedDescriptor = updatedDescriptor?.withDesign(.serif)
                case .monospace:
                    updatedDescriptor = updatedDescriptor?.withDesign(.monospaced)
                case .round:
                    updatedDescriptor = updatedDescriptor?.withDesign(.rounded)
                default:
                    updatedDescriptor = updatedDescriptor?.withDesign(.default)
            }
            if #available(iOS 14.0, *) {
                if weight != .regular {
                    updatedDescriptor = updatedDescriptor?.addingAttributes([
                        UIFontDescriptor.AttributeName.traits: [UIFontDescriptor.TraitKey.weight: weight.weight]
                    ])
                }
            }
            if #available(iOS 16.0, *) {
                if width != .standard {
                    updatedDescriptor = updatedDescriptor?.addingAttributes([
                        UIFontDescriptor.AttributeName.traits: [UIFontDescriptor.TraitKey.width: width.width]
                    ])
                }
            }
            
            let font: UIFont
            if let updatedDescriptor = updatedDescriptor {
                font = UIFont(descriptor: updatedDescriptor, size: size)
            } else {
                font = UIFont(descriptor: descriptor, size: size)
            }
            
            self.cache.set(font, key: key)
            
            return font
        } else {
            let font: UIFont
            switch design {
                case .regular, .round:
                    if traits.contains(.italic) {
                        if let descriptor = UIFont.systemFont(ofSize: size, weight: weight.weight).fontDescriptor.withSymbolicTraits([.traitItalic]) {
                            font = UIFont(descriptor: descriptor, size: size)
                        } else {
                            font = UIFont.italicSystemFont(ofSize: size)
                        }
                    } else {
                        return UIFont.systemFont(ofSize: size, weight: weight.weight)
                    }
                case .serif:
                    if weight.isBold && traits.contains(.italic) {
                        font = UIFont(name: "Georgia-BoldItalic", size: size - 1.0) ?? UIFont.systemFont(ofSize: size)
                    } else if weight.isBold {
                        font = UIFont(name: "Georgia-Bold", size: size - 1.0) ?? UIFont.systemFont(ofSize: size)
                    } else if traits.contains(.italic) {
                        font = UIFont(name: "Georgia-Italic", size: size - 1.0) ?? UIFont.systemFont(ofSize: size)
                    } else {
                        font = UIFont(name: "Georgia", size: size - 1.0) ?? UIFont.systemFont(ofSize: size)
                    }
                case .monospace:
                    if weight.isBold && traits.contains(.italic) {
                        font = UIFont(name: "Menlo-BoldItalic", size: size - 1.0) ?? UIFont.systemFont(ofSize: size)
                    } else if weight.isBold {
                        font = UIFont(name: "Menlo-Bold", size: size - 1.0) ?? UIFont.systemFont(ofSize: size)
                    } else if traits.contains(.italic) {
                        font = UIFont(name: "Menlo-Italic", size: size - 1.0) ?? UIFont.systemFont(ofSize: size)
                    } else {
                        font = UIFont(name: "Menlo", size: size - 1.0) ?? UIFont.systemFont(ofSize: size)
                    }
                case .camera:
                    func encodeText(string: String, key: Int16) -> String {
                        let nsString = string as NSString
                        let result = NSMutableString()
                        for i in 0 ..< nsString.length {
                            var c: unichar = nsString.character(at: i)
                            c = unichar(Int16(c) + key)
                            result.append(NSString(characters: &c, length: 1) as String)
                        }
                        return result as String
                    }
                    if case .semibold = weight {
                        font = UIFont(name: encodeText(string: "TGDbnfsb.Tfnjcpme", key: -1), size: size) ?? UIFont.systemFont(ofSize: size, weight: weight.weight)
                    } else {
                        font = UIFont(name: encodeText(string: "TGDbnfsb.Sfhvmbs", key: -1), size: size) ?? UIFont.systemFont(ofSize: size, weight: weight.weight)
                    }
            }
            
            self.cache.set(font, key: key)
            
            return font
        }
    }
    
    public static func regular(_ size: CGFloat) -> UIFont {
        return self.with(size: size)
    }
    
    public static func medium(_ size: CGFloat) -> UIFont {
        return self.with(size: size, weight: .medium)
    }
    
    public static func semibold(_ size: CGFloat) -> UIFont {
        return self.with(size: size, weight: .semibold)
    }
    
    public static func bold(_ size: CGFloat) -> UIFont {
        if UserDefaults.standard.string(forKey: "mechagram.visual.font.app")?.hasPrefix("custom:") == true { return self.with(size: size, weight: .bold) }
        if #available(iOS 8.2, *) {
            return UIFont.boldSystemFont(ofSize: size)
        } else {
            return CTFontCreateWithName("HelveticaNeue-Bold" as CFString, size, nil)
        }
    }
    
    public static func heavy(_ size: CGFloat) -> UIFont {
        return self.with(size: size, design: .regular, weight: .heavy, traits: [])
    }
    
    public static func light(_ size: CGFloat) -> UIFont {
        return self.with(size: size, weight: .light)
    }
    
    public static func semiboldItalic(_ size: CGFloat) -> UIFont {
        if let descriptor = UIFont.systemFont(ofSize: size).fontDescriptor.withSymbolicTraits([.traitBold, .traitItalic]) {
            return UIFont(descriptor: descriptor, size: size)
        } else {
            return self.with(size: size, traits: [.italic])
        }
    }
    
    public static func mediumItalic(_ size: CGFloat) -> UIFont {
        if let descriptor = UIFont.systemFont(ofSize: size, weight: .medium).fontDescriptor.withSymbolicTraits([.traitItalic]) {
            return UIFont(descriptor: descriptor, size: size)
        } else {
            return self.with(size: size, traits: [.italic])
        }
    }
    
    public static func monospace(_ size: CGFloat) -> UIFont {
        return UIFont(name: "Menlo-Regular", size: size - 1.0) ?? UIFont.systemFont(ofSize: size)
    }
    
    public static func semiboldMonospace(_ size: CGFloat) -> UIFont {
        return UIFont(name: "Menlo-Bold", size: size - 1.0) ?? UIFont.systemFont(ofSize: size)
    }
    
    public static func italicMonospace(_ size: CGFloat) -> UIFont {
        return UIFont(name: "Menlo-Italic", size: size - 1.0) ?? UIFont.systemFont(ofSize: size)
    }
    
    public static func semiboldItalicMonospace(_ size: CGFloat) -> UIFont {
        return UIFont(name: "Menlo-BoldItalic", size: size - 1.0) ?? UIFont.systemFont(ofSize: size)
    }
    
    public static func italic(_ size: CGFloat) -> UIFont {
        return self.with(size: size, traits: [.italic])
    }
}

public extension NSAttributedString {
    convenience init(string: String, font: UIFont? = nil, textColor: UIColor = UIColor.black, paragraphAlignment: NSTextAlignment? = nil) {
        var attributes: [NSAttributedString.Key: AnyObject] = [:]
        if let font = font {
            attributes[NSAttributedString.Key.font] = font
        }
        attributes[NSAttributedString.Key.foregroundColor] = textColor
        if let paragraphAlignment = paragraphAlignment {
            let paragraphStyle = NSMutableParagraphStyle()
            paragraphStyle.alignment = paragraphAlignment
            attributes[NSAttributedString.Key.paragraphStyle] = paragraphStyle
        }
        self.init(string: string, attributes: attributes)
    }
}
