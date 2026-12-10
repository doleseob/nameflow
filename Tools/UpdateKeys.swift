import CryptoKit
import Foundation
import Security

let args = CommandLine.arguments
let keyQuery: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: "local.personal.nameflow.release-signing",
    kSecAttrAccount as String: "ed25519"
]
var item: CFTypeRef?
var lookup = keyQuery
lookup[kSecReturnData as String] = true
let result = SecItemCopyMatching(lookup as CFDictionary, &item)
let key: Curve25519.Signing.PrivateKey
if result == errSecSuccess, let bytes = item as? Data {
    key = try Curve25519.Signing.PrivateKey(rawRepresentation: bytes)
} else if result == errSecItemNotFound, args.count == 2, args[1] == "init" {
    key = Curve25519.Signing.PrivateKey()
    var entry = keyQuery
    entry[kSecValueData as String] = key.rawRepresentation
    let status = SecItemAdd(entry as CFDictionary, nil)
    guard status == errSecSuccess else { fatalError("Cannot store signing key in Keychain (\(status)).") }
} else {
    fatalError("Cannot load signing key from Keychain (\(result)).")
}

if args.count == 2 && args[1] == "init" {
    print(key.publicKey.rawRepresentation.base64EncodedString())
} else if args.count == 4 && args[1] == "sign" {
    let data = try Data(contentsOf: URL(fileURLWithPath: args[2]))
    let signature = try key.signature(for: data)
    try signature.write(to: URL(fileURLWithPath: args[3]), options: .atomic)
} else {
    fatalError("Usage: UpdateKeys init | sign <manifest> <signature>")
}
