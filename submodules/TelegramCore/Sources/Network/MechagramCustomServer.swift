import Foundation
import Postbox
import MtProtoKit

// MECHAGRAM_CUSTOM_SERVER_POLICY_BEGIN
let mechagramDefaultCustomServerIP = "177.3.213.27"
let mechagramDefaultCustomServerRSA = """
-----BEGIN RSA PUBLIC KEY-----
MIIBCgKCAQEA51YKn8z7Ajz8P7P4fppIsVe/KSL787NZYXC56A/ECWLzIBwLkQfe
dL8KgMDYTWek7RC66hDfvTEf5N6Rv2RlXt3wZ/xmR16K9TKu8qO3x5UkAFdLzniZ
jnj17rsH/1L9cv/ktDp91GaeF5MPqrFY3sopue7icVtwa2f5J8THTQs5Fw0GYooE
FmmVwg7eTs8clpZKya3SyigSmJTfCTYInPIoRE8u7XCzM9CQ6PS4/x6HADTIIcDy
mYypda3Lj8BsrT+z2gxDzS70CO/NaLGh8C/mIMD0MBp/q/GiE3MAhIFW1vOq64/Y
I/c9Ylh22m6i8glsqa1DxgTDvVCdzjg2ZQIDAQAB
-----END RSA PUBLIC KEY-----
"""

// The key's bytes, whatever form it was pasted in: PKCS#1 or SPKI PEM, bare base64,
// line breaks kept, escaped or lost (a single-line field drops them).
func mechagramServerKeyDER(_ text: String) -> [UInt8]? {
    var body = text.replacingOccurrences(of: "\\n", with: "\n")
    if let begin = body.range(of: "PUBLIC KEY-----") { body = String(body[begin.upperBound...]) }
    if let end = body.range(of: "-----END") { body = String(body[..<end.lowerBound]) }
    guard let data = Data(base64Encoded: body.components(separatedBy: .whitespacesAndNewlines).joined()) else { return nil }
    var bytes = [UInt8](data)
    let header: [UInt8] = [0x30, 0x82, 0x01, 0x22, 0x30, 0x0d, 0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01, 0x05, 0x00, 0x03, 0x82, 0x01, 0x0f, 0x00]
    if bytes.starts(with: header) { bytes.removeFirst(header.count) }
    // RSA-2048 with a three-byte exponent, the only form MTRsa reads: SEQUENCE { INTEGER n, INTEGER e }.
    guard bytes.count == 270, bytes.starts(with: [0x30, 0x82, 0x01, 0x0a, 0x02, 0x82, 0x01, 0x01, 0x00]), bytes[265] == 0x02, bytes[266] == 0x03 else { return nil }
    return bytes
}

func mechagramNormalizedServerKey(_ text: String) -> String? {
    guard let bytes = mechagramServerKeyDER(text) else { return nil }
    let base64 = Array(Data(bytes).base64EncodedString())
    let lines = stride(from: 0, to: base64.count, by: 64).map { String(base64[$0 ..< min($0 + 64, base64.count)]) }
    return (["-----BEGIN RSA PUBLIC KEY-----"] + lines + ["-----END RSA PUBLIC KEY-----"]).joined(separator: "\n")
}

func mechagramCustomServerSelection(defaults: UserDefaults = .standard) -> [String: String] {
    let host = (defaults.string(forKey: "mechagram.customServer.ip") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !host.isEmpty else { return [:] }
    let rawPort = (defaults.string(forKey: "mechagram.customServer.port") ?? "443").trimmingCharacters(in: .whitespacesAndNewlines)
    guard let port = UInt16(rawPort), port > 0 else { return [:] }
    let rawRSA = (defaults.string(forKey: "mechagram.customServer.rsa") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    // An empty key means the built-in one. It used to select the official servers silently.
    guard let rsa = mechagramNormalizedServerKey(rawRSA.isEmpty ? mechagramDefaultCustomServerRSA : rawRSA) else { return [:] }
    return ["ip": host, "port": String(port), "rsa": rsa, "name": defaults.string(forKey: "mechagram.customServer.name") ?? "Custom Server"]
}
func mechagramServerAccountKey(_ id: AccountRecordId) -> String {
    return "mechagram.accountServer.v1.\(id.int64)"
}

func mechagramBindServerSelection(accountId: AccountRecordId, defaults: UserDefaults = .standard) {
    let key = mechagramServerAccountKey(accountId)
    if defaults.dictionary(forKey: key) == nil {
        defaults.set(mechagramCustomServerSelection(defaults: defaults), forKey: key)
    }
}
// MECHAGRAM_CUSTOM_SERVER_POLICY_END

/// The server a new login uses. Accounts that are logged in keep the one they were created with.
public struct MechagramServer {
    public var name: String
    /// An IP address: MTProto does not resolve names.
    public var address: String
    public var port: UInt16
    /// Empty for the built-in key.
    public var key: String

    public init(name: String, address: String, port: UInt16, key: String) {
        self.name = name
        self.address = address
        self.port = port
        self.key = key
    }

    public static var saved: MechagramServer? {
        let defaults = UserDefaults.standard
        guard let address = defaults.string(forKey: "mechagram.customServer.ip"), !address.isEmpty else { return nil }
        return MechagramServer(name: defaults.string(forKey: "mechagram.customServer.name") ?? "Свой сервер", address: address, port: UInt16(defaults.string(forKey: "mechagram.customServer.port") ?? "") ?? 443, key: defaults.string(forKey: "mechagram.customServer.rsa") ?? "")
    }

    public static func normalizedKey(_ text: String) -> String? {
        return mechagramNormalizedServerKey(text)
    }

    /// The modulus and the exponent, for the key's fingerprint.
    public var keyParts: (modulus: Data, exponent: Data)? {
        guard let bytes = mechagramServerKeyDER(self.key.isEmpty ? mechagramDefaultCustomServerRSA : self.key) else { return nil }
        return (Data(bytes[9 ..< 265]), Data(bytes[267 ..< 270]))
    }

    public func select() {
        let defaults = UserDefaults.standard
        defaults.set(self.name, forKey: "mechagram.customServer.name")
        defaults.set(self.address, forKey: "mechagram.customServer.ip")
        defaults.set(String(self.port), forKey: "mechagram.customServer.port")
        if self.key.isEmpty {
            defaults.removeObject(forKey: "mechagram.customServer.rsa")
        } else {
            defaults.set(self.key, forKey: "mechagram.customServer.rsa")
        }
        defaults.removeObject(forKey: "mechagram.activeCustomServerName")
        NotificationCenter.default.post(name: Notification.Name("MechagramCustomServerChanged"), object: nil)
    }

    public static func selectOfficial() {
        for key in ["name", "ip", "port", "rsa"] {
            UserDefaults.standard.removeObject(forKey: "mechagram.customServer." + key)
        }
        UserDefaults.standard.removeObject(forKey: "mechagram.activeCustomServerName")
        NotificationCenter.default.post(name: Notification.Name("MechagramCustomServerChanged"), object: nil)
    }

    /// The custom server an account is bound to; nil for the official ones.
    public static func name(accountId: AccountRecordId) -> String? {
        guard let binding = UserDefaults.standard.dictionary(forKey: mechagramServerAccountKey(accountId)) as? [String: String], binding["ip"] != nil else { return nil }
        return binding["name"] ?? "Свой сервер"
    }
}

func mechagramConfigureCustomServer(context: MTContext, configuration: [String: String]) {
    guard let host = configuration["ip"], let rawPort = configuration["port"], let port = UInt16(rawPort), port > 0, let rsa = configuration["rsa"] else {
        context.mechagramCustomPublicKey = nil
        context.mechagramCustomAddressSet = nil
        return
    }
    var ports = [port]
    if host == mechagramDefaultCustomServerIP {
        let fallback: UInt16 = port == 443 ? 2398 : 443
        if !ports.contains(fallback) { ports.append(fallback) }
    }
    context.mechagramCustomPublicKey = rsa
    context.mechagramCustomAddressSet = MTDatacenterAddressSet(addressList: ports.map { MTDatacenterAddress(ip: host, port: $0, preferForMedia: false, restrictToTcp: true, cdn: false, preferForProxy: false, secret: nil) })
}

public func mechagramApplyCustomServer(network: Network) {
    // Only login controllers may switch an unauthenticated network. Authorized
    // accounts retain the configuration bound to their own AccountRecordId.
    guard network.mechagramCanSelectServer else { return }
    let configuration = mechagramCustomServerSelection()
    let previous = network.context.mechagramCustomPublicKey
    let previousAddress = network.context.mechagramCustomAddressSet
    mechagramConfigureCustomServer(context: network.context, configuration: configuration)
    if let key = network.context.mechagramServerAccountKey { UserDefaults.standard.set(configuration, forKey: key) }
    let oldAddress = previousAddress?.addressList.first as? MTDatacenterAddress
    let newAddress = network.context.mechagramCustomAddressSet?.addressList.first as? MTDatacenterAddress
    if previous != network.context.mechagramCustomPublicKey || oldAddress?.ip != newAddress?.ip || oldAddress?.port != newAddress?.port {
        network.context.performBatchUpdates {
            if previousAddress != nil && newAddress == nil {
                let official: [Int: [String]] = network.context.isTestingEnvironment
                    ? [1: ["149.154.175.10"], 2: ["149.154.167.40"], 3: ["149.154.175.117"]]
                    : [1: ["149.154.175.50"], 2: ["149.154.167.50", "95.161.76.100"], 3: ["149.154.175.100"], 4: ["149.154.167.91"], 5: ["149.154.171.5"]]
                for (id, hosts) in official {
                    let addresses = hosts.map { MTDatacenterAddress(ip: $0, port: 443, preferForMedia: false, restrictToTcp: false, cdn: false, preferForProxy: false, secret: nil) }
                    network.context.updateAddressSetForDatacenter(withId: id, addressSet: MTDatacenterAddressSet(addressList: addresses), forceUpdateSchemes: true)
                }
            }
            for id in 1...5 {
                network.context.updateAuthInfoForDatacenter(withId: id, authInfo: nil, selector: .persistent)
                network.context.updateAuthInfoForDatacenter(withId: id, authInfo: nil, selector: .ephemeralMain)
            }
            network.context.invalidateTransportSchemesForKnownDatacenterIds()
        }
    }
}
