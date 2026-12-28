import Foundation
import UIKit
import Network
import CryptoKit
import CommonCrypto
import TelegramCore

/// Asks a server for its key before a login relies on it: MTProto's first, unencrypted request over the obfuscated
/// transport the app itself uses. A wrong address or key otherwise shows only as an endless "Connecting…".
private final class MechagramServerProbe: @unchecked Sendable {
    enum Result {
        case ready
        case noConnection
        case noAnswer
        case otherKey
    }

    private let queue = DispatchQueue(label: "mechagram.server-probe")
    private let connection: NWConnection
    private let fingerprint: Data
    private let nonce = MechagramServerProbe.random(16)
    private var encryptor: CCCryptorRef?
    private var decryptor: CCCryptorRef?
    private var received = Data()
    private var isConnected = false
    private var completion: ((Result) -> Void)?

    init?(server: MechagramServer, completion: @escaping (Result) -> Void) {
        guard let port = NWEndpoint.Port(rawValue: server.port), let parts = server.keyParts else {
            return nil
        }
        // SHA-1 of the TL-serialized (n, e); its last eight bytes.
        var key = Data([0xfe, 0x00, 0x01, 0x00])
        key.append(parts.modulus)
        key.append(0x03)
        key.append(parts.exponent)
        self.fingerprint = Data(Insecure.SHA1.hash(data: key).suffix(8))
        self.connection = NWConnection(host: NWEndpoint.Host(server.address), port: port, using: .tcp)
        self.completion = completion
    }

    deinit {
        if let encryptor = self.encryptor {
            CCCryptorRelease(encryptor)
        }
        if let decryptor = self.decryptor {
            CCCryptorRelease(decryptor)
        }
    }

    func start() {
        // The handlers keep the probe alive until it finishes.
        self.connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                self.isConnected = true
                self.sendRequest()
            case .failed:
                self.finish(self.isConnected ? .noAnswer : .noConnection)
            default:
                break
            }
        }
        self.connection.start(queue: self.queue)
        self.queue.asyncAfter(deadline: .now() + 8.0) {
            self.finish(self.isConnected ? .noAnswer : .noConnection)
        }
    }

    private func finish(_ result: Result) {
        guard let completion = self.completion else {
            return
        }
        self.completion = nil
        self.connection.stateUpdateHandler = nil
        self.connection.cancel()
        DispatchQueue.main.async {
            completion(result)
        }
    }

    private func sendRequest() {
        var header = MechagramServerProbe.random(64)
        // Not the first bytes of another transport.
        header[0] = 0x11
        header[4] |= 0x01
        header.replaceSubrange(56 ..< 62, with: [0xef, 0xef, 0xef, 0xef, 0x02, 0x00])
        let reversed = Data(header[8 ..< 56].reversed())
        self.encryptor = MechagramServerProbe.cryptor(key: Data(header[8 ..< 40]), iv: Data(header[40 ..< 56]))
        self.decryptor = MechagramServerProbe.cryptor(key: Data(reversed[0 ..< 32]), iv: Data(reversed[32 ..< 48]))

        // auth_key_id = 0, message id, length, req_pq_multi#be7e8ef1 nonce:int128
        var message = Data(count: 8)
        MechagramServerProbe.append(UInt64(Date().timeIntervalSince1970) << 32, to: &message)
        MechagramServerProbe.append(UInt32(20), to: &message)
        MechagramServerProbe.append(UInt32(0xbe7e8ef1), to: &message)
        message.append(self.nonce)

        guard let encryptedHeader = self.crypt(self.encryptor, header), let encryptedMessage = self.crypt(self.encryptor, Data([UInt8(message.count / 4)]) + message) else {
            self.finish(.noAnswer)
            return
        }
        self.connection.send(content: Data(header[0 ..< 56]) + Data(encryptedHeader[56 ..< 64]) + encryptedMessage, completion: .contentProcessed({ _ in }))
        self.receive()
    }

    private func receive() {
        self.connection.receive(minimumIncompleteLength: 1, maximumLength: 4096, completion: { data, _, isComplete, error in
            if let data, !data.isEmpty, let decrypted = self.crypt(self.decryptor, data) {
                self.received.append(decrypted)
                if let result = self.parse([UInt8](self.received)) {
                    self.finish(result)
                    return
                }
            }
            if isComplete || error != nil {
                self.finish(.noAnswer)
            } else {
                self.receive()
            }
        })
    }

    /// resPQ#05162463 nonce:int128 server_nonce:int128 pq:string server_public_key_fingerprints:Vector<long>
    private func parse(_ packet: [UInt8]) -> Result? {
        guard let length = packet.first, packet.count >= 1 + Int(length) * 4 else {
            return nil
        }
        let body = Array(packet[1 ..< 1 + Int(length) * 4])
        guard body.count > 56, body[20 ..< 24].elementsEqual([0x63, 0x24, 0x16, 0x05]), body[24 ..< 40].elementsEqual(self.nonce) else {
            return .noAnswer
        }
        let vector = 56 + (1 + Int(body[56]) + 3) / 4 * 4
        guard body.count >= vector + 8 else {
            return .noAnswer
        }
        for offset in stride(from: vector + 8, through: body.count - 8, by: 8) {
            if body[offset ..< offset + 8].elementsEqual(self.fingerprint) {
                return .ready
            }
        }
        return .otherKey
    }

    private func crypt(_ cryptor: CCCryptorRef?, _ data: Data) -> Data? {
        guard let cryptor else {
            return nil
        }
        let input = [UInt8](data)
        var output = [UInt8](repeating: 0, count: input.count)
        var moved = 0
        guard CCCryptorUpdate(cryptor, input, input.count, &output, output.count, &moved) == CCCryptorStatus(kCCSuccess) else {
            return nil
        }
        return Data(output[0 ..< moved])
    }

    private static func cryptor(key: Data, iv: Data) -> CCCryptorRef? {
        var result: CCCryptorRef?
        CCCryptorCreateWithMode(CCOperation(kCCEncrypt), CCMode(kCCModeCTR), CCAlgorithm(kCCAlgorithmAES), CCPadding(ccNoPadding), [UInt8](iv), [UInt8](key), key.count, nil, 0, 0, CCModeOptions(kCCModeOptionCTR_BE), &result)
        return result
    }

    private static func random(_ count: Int) -> Data {
        return Data((0 ..< count).map { _ in UInt8.random(in: 0 ... 255) })
    }

    private static func append<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
}

/// The first IPv4 address of a host name, else its IPv6 one; an IP address is returned as it is.
private func mechagramResolveHost(_ host: String, completion: @escaping (String?) -> Void) {
    DispatchQueue.global(qos: .userInitiated).async {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var list: UnsafeMutablePointer<addrinfo>?
        var v4: String?
        var v6: String?
        if getaddrinfo(host, nil, &hints, &list) == 0 {
            var item = list
            while let current = item {
                var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(current.pointee.ai_addr, current.pointee.ai_addrlen, &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                    if current.pointee.ai_family == AF_INET {
                        v4 = v4 ?? String(cString: buffer)
                    } else if current.pointee.ai_family == AF_INET6 {
                        v6 = v6 ?? String(cString: buffer)
                    }
                }
                item = current.pointee.ai_next
            }
            freeaddrinfo(list)
        }
        let result = v4 ?? v6
        DispatchQueue.main.async {
            completion(result)
        }
    }
}

/// The choice of the server before a login: the official ones, the saved one, or a new one. `completion` runs once the
/// choice is stored.
public func mechagramPresentServerMenu(from controller: UIViewController, completion: @escaping () -> Void) {
    let alert = UIAlertController(title: "Выбор сервера", message: "На каком сервере войти в аккаунт? Уже добавленные аккаунты останутся на своих серверах.", preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: "Официальный Telegram", style: .default, handler: { _ in
        MechagramServer.selectOfficial()
        completion()
    }))
    if let server = MechagramServer.saved {
        alert.addAction(UIAlertAction(title: "\(server.name) (\(server.address):\(server.port))", style: .default, handler: { [weak controller] _ in
            if let controller {
                mechagramConnect(server, from: controller, completion: completion)
            }
        }))
    }
    alert.addAction(UIAlertAction(title: MechagramServer.saved == nil ? "Свой сервер…" : "Изменить свой сервер…", style: .default, handler: { [weak controller] _ in
        if let controller {
            mechagramEditServer([MechagramServer.saved?.name ?? "", MechagramServer.saved?.address ?? "", MechagramServer.saved.map { String($0.port) } ?? "443", MechagramServer.saved?.key ?? ""], error: nil, from: controller, completion: completion)
        }
    }))
    alert.addAction(UIAlertAction(title: "Отмена", style: .cancel))
    controller.present(alert, animated: true)
}

private func mechagramEditServer(_ values: [String], error: String?, from controller: UIViewController, completion: @escaping () -> Void) {
    let alert = UIAlertController(title: error == nil ? "Свой сервер" : "Проверьте данные", message: error ?? "Если ключ не указать, будет использован встроенный ключ Mechagram.", preferredStyle: .alert)
    for (index, placeholder) in ["Название", "IP-адрес или домен", "Порт (обычно 443)", "Публичный ключ RSA"].enumerated() {
        alert.addTextField { field in
            field.placeholder = placeholder
            field.text = values[index]
            field.autocorrectionType = .no
            field.autocapitalizationType = index == 0 ? .words : .none
            field.keyboardType = index == 1 ? .URL : (index == 2 ? .numberPad : .default)
        }
    }
    alert.addAction(UIAlertAction(title: "Отмена", style: .cancel))
    alert.addAction(UIAlertAction(title: "Подключиться", style: .default, handler: { [weak controller, weak alert] _ in
        guard let controller, let alert else {
            return
        }
        let entered = (alert.textFields ?? []).map { ($0.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        guard entered.count == 4 else {
            return
        }
        let retry: (String) -> Void = { [weak controller] message in
            if let controller {
                mechagramEditServer(entered, error: message, from: controller, completion: completion)
            }
        }
        guard !entered[1].isEmpty else {
            retry("Укажите IP-адрес или домен сервера.")
            return
        }
        guard let port = UInt16(entered[2].isEmpty ? "443" : entered[2]), port > 0 else {
            retry("Порт — это число от 1 до 65535.")
            return
        }
        var key = ""
        if !entered[3].isEmpty {
            guard let normalized = MechagramServer.normalizedKey(entered[3]) else {
                retry("Ключ не распознан. Нужен публичный ключ RSA на 2048 бит целиком, вместе со строками BEGIN и END.")
                return
            }
            key = normalized
        }
        mechagramResolveHost(entered[1], completion: { [weak controller] address in
            guard let address else {
                retry("Не удалось найти адрес «\(entered[1])». Проверьте его и интернет.")
                return
            }
            if let controller {
                mechagramConnect(MechagramServer(name: entered[0].isEmpty ? "Свой сервер" : entered[0], address: address, port: port, key: key), from: controller, completion: completion)
            }
        })
    }))
    controller.present(alert, animated: true)
}

private func mechagramConnect(_ server: MechagramServer, from controller: UIViewController, completion: @escaping () -> Void) {
    let values = [server.name, server.address, String(server.port), server.key]
    let accept: () -> Void = {
        server.select()
        completion()
    }
    let progress = UIAlertController(title: "Проверяю сервер…", message: "\(server.address):\(server.port)", preferredStyle: .alert)
    let probe = MechagramServerProbe(server: server, completion: { [weak controller] result in
        progress.dismiss(animated: true, completion: {
            guard let controller else {
                return
            }
            let message: String
            switch result {
            case .ready:
                accept()
                return
            case .noConnection:
                message = "Сервер не отвечает. Проверьте, что он запущен, а адрес и порт указаны верно."
            case .noAnswer:
                message = "По этому адресу нет ответа от сервера Telegram. Возможно, серверная программа не запущена или указан другой порт."
            case .otherKey:
                message = "Сервер работает, но у него другой ключ RSA. Вставьте публичный ключ этого сервера."
            }
            let alert = UIAlertController(title: "Не удалось подключиться", message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Изменить данные", style: .default, handler: { [weak controller] _ in
                if let controller {
                    mechagramEditServer(values, error: nil, from: controller, completion: completion)
                }
            }))
            alert.addAction(UIAlertAction(title: "Всё равно войти", style: .default, handler: { _ in
                accept()
            }))
            alert.addAction(UIAlertAction(title: "Отмена", style: .cancel))
            controller.present(alert, animated: true)
        })
    })
    guard let probe else {
        mechagramEditServer(values, error: "Ключ сервера повреждён. Вставьте его заново или оставьте поле пустым.", from: controller, completion: completion)
        return
    }
    controller.present(progress, animated: true, completion: {
        probe.start()
    })
}
