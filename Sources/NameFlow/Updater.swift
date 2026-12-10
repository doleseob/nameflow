import AppKit
import CryptoKit
import Foundation
import RenameCore
import SwiftUI

private let updateRepository = "doleseob/nameflow"
private let releaseAPI = URL(string: "https://api.github.com/repos/\(updateRepository)/releases/latest")!

private struct Release: Decodable, Sendable {
    struct Asset: Decodable, Sendable {
        let id: Int
        let name: String
        let browser_download_url: String
    }
    let tag_name: String
    let assets: [Asset]
}

private struct UpdateManifest: Codable, Sendable {
    let version: String
    let build: Int
    let asset: String
    let sha256: String
    let notes: [String: String]
}

private enum UpdateError: LocalizedError {
    case authentication, response, signature, archive, unsupportedRelease

    var errorDescription: String? {
        switch self {
        case .authentication: U("Sign in to GitHub CLI with gh auth login and make sure your account can read the private nameflow repository.")
        case .response: U("GitHub could not provide the update. Try again later.")
        case .signature: U("The update signature could not be verified.")
        case .archive: U("The downloaded installer package is invalid.")
        case .unsupportedRelease: U("GitHub does not have a signed update for this build yet.")
        }
    }
}

func U(_ key: String) -> String {
    let language = CoreLocalization.language
    guard let folder = Bundle.module.url(forResource: language, withExtension: "lproj"),
          let bundle = Bundle(url: folder) else { return key }
    return bundle.localizedString(forKey: key, value: key, table: "Updater")
}

private struct GitHubUpdates: Sendable {
    let publicKey: String
    let build: Int

    private func token() throws -> String {
        let locations = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/local/homebrew/bin/gh"]
        guard let path = locations.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw UpdateError.authentication
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = ["auth", "token", "--hostname", "github.com"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let bytes = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let value = String(data: bytes, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else { throw UpdateError.authentication }
        return value
    }

    private func request(_ url: URL, token: String?, binary: Bool = false) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 30)
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        request.setValue(binary ? "application/octet-stream" : "application/vnd.github+json", forHTTPHeaderField: "Accept")
        let session = URLSession(configuration: .ephemeral, delegate: RedirectPolicy(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw UpdateError.response }
        if [401, 403, 404].contains(http.statusCode) { throw UpdateError.authentication }
        guard http.statusCode == 200 else { throw UpdateError.response }
        return data
    }

    private func asset(_ item: Release.Asset, token: String?) async throws -> Data {
        let url: URL
        if token == nil {
            guard let publicURL = URL(string: item.browser_download_url),
                  publicURL.scheme == "https", publicURL.host == "github.com",
                  publicURL.path.hasPrefix("/" + updateRepository + "/releases/download/") else { throw UpdateError.response }
            url = publicURL
        } else {
            url = URL(string: "https://api.github.com/repos/\(updateRepository)/releases/assets/\(item.id)")!
        }
        return try await request(url, token: token, binary: true)
    }

    struct Available: Sendable {
        fileprivate let manifest: UpdateManifest
        fileprivate let asset: Release.Asset
        fileprivate let authenticated: Bool
    }

    func check() async throws -> Available? {
        let token: String?
        let response: Data
        do {
            response = try await request(releaseAPI, token: nil)
            token = nil
        } catch UpdateError.authentication {
            token = try self.token()
            response = try await request(releaseAPI, token: token)
        }
        let release = try JSONDecoder().decode(Release.self, from: response)
        guard let json = release.assets.first(where: { $0.name == "nameflow-package-update.json" }),
              let sig = release.assets.first(where: { $0.name == "nameflow-package-update.sig" }) else {
            throw UpdateError.unsupportedRelease
        }
        async let manifestData = asset(json, token: token)
        async let signatureData = asset(sig, token: token)
        let (data, signature) = try await (manifestData, signatureData)
        guard let keyData = Data(base64Encoded: publicKey),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
              key.isValidSignature(signature, for: data) else { throw UpdateError.signature }
        let manifest = try JSONDecoder().decode(UpdateManifest.self, from: data)
        #if arch(arm64)
        let architecture = "arm64"
        #elseif arch(x86_64)
        let architecture = "x86_64"
        #else
        throw UpdateError.unsupportedRelease
        #endif
        let expectedAsset = "nameflow-v\(manifest.version)-macOS-\(architecture).pkg"
        guard manifest.build > 0,
              manifest.version.unicodeScalars.allSatisfy({ CharacterSet(charactersIn: "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ.-").contains($0) }),
              manifest.version.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+(?:-[A-Za-z0-9.-]+)?$"#, options: .regularExpression) != nil,
              manifest.asset == expectedAsset,
              manifest.asset == (manifest.asset as NSString).lastPathComponent,
              !manifest.asset.contains("\\"),
              manifest.sha256.range(of: #"^[A-Fa-f0-9]{64}$"#, options: .regularExpression) != nil,
              release.tag_name == "v" + manifest.version,
              let archive = release.assets.first(where: { $0.name == manifest.asset }) else {
            throw UpdateError.unsupportedRelease
        }
        return manifest.build > build ? Available(manifest: manifest, asset: archive, authenticated: token != nil) : nil
    }

    func stage(_ update: Available) async throws -> URL {
        let package = try await asset(update.asset, token: update.authenticated ? token() : nil)
        let digest = SHA256.hash(data: package).map { String(format: "%02x", $0) }.joined()
        guard digest == update.manifest.sha256.lowercased() else { throw UpdateError.signature }
        // Flat macOS installer packages are XAR archives. The signed manifest and
        // digest authenticate the complete bytes before anything reaches Installer.
        guard package.prefix(4) == Data("xar!".utf8) else { throw UpdateError.archive }
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("nameflow-package-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            let installer = root.appendingPathComponent(update.manifest.asset)
            try package.write(to: installer, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: installer.path)
            return installer
        } catch {
            try? fm.removeItem(at: root)
            throw error
        }
    }

}

private final class RedirectPolicy: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        guard request.url?.scheme == "https",
              let host = request.url?.host,
              host == "api.github.com" || host.hasSuffix(".githubusercontent.com") else {
            completionHandler(nil)
            return
        }
        var next = request
        if host != "api.github.com" { next.setValue(nil, forHTTPHeaderField: "Authorization") }
        completionHandler(next)
    }
}

@MainActor
final class AppUpdater: ObservableObject {
    @Published private(set) var busy = false
    private let pendingKey = "nameflow.update.pending"

    func showInstalledNotice() {
        guard let pending = UserDefaults.standard.dictionary(forKey: pendingKey),
              let targetText = pending["build"] as? String, let target = Int(targetText), target > 0,
              let currentText = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              let current = Int(currentText), current >= target,
              let notes = pending["notes"] as? String else { return }
        // Canceling Installer or reopening the old app is not a failed update.
        // Retain the pending notice until this build or a newer build really runs.
        UserDefaults.standard.removeObject(forKey: pendingKey)
        if let path = pending["package"] as? String {
            let package = URL(fileURLWithPath: path).standardizedFileURL
            let parent = package.deletingLastPathComponent()
            let temporaryRoot = FileManager.default.temporaryDirectory.standardizedFileURL.path + "/"
            if parent.path.hasPrefix(temporaryRoot), parent.lastPathComponent.hasPrefix("nameflow-package-"), package.pathExtension == "pkg" {
                try? FileManager.default.removeItem(at: parent)
            }
        }
        alert(U("nameflow was updated"), notes)
    }

    func check(hasPendingEdits: @escaping () -> Bool) {
        guard !busy else { return }
        guard let key = Bundle.main.object(forInfoDictionaryKey: "NameFlowUpdatePublicKey") as? String,
              let buildText = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              let build = Int(buildText) else { return }
        busy = true
        let service = GitHubUpdates(publicKey: key, build: build)
        Task {
            defer { busy = false }
            do {
                guard let update = try await service.check() else {
                    alert(U("You're up to date"), "")
                    return
                }
                let notes = update.manifest.notes[CoreLocalization.language]
                    ?? update.manifest.notes["en"] ?? ""
                let dialog = NSAlert()
                dialog.messageText = "nameflow \(update.manifest.version)"
                dialog.informativeText = [U("The macOS Installer will guide you through the update. nameflow stays open until installation begins, then reopens after installation. Do not edit filenames while Installer is open."), notes].joined(separator: "\n\n")
                dialog.addButton(withTitle: U("Open Installer"))
                dialog.addButton(withTitle: U("Later"))
                guard dialog.runModal() == .alertFirstButtonReturn else { return }
                guard !hasPendingEdits() else {
                    alert(U("Save your work first"), U("Save or undo your filename drafts before installing."))
                    return
                }
                let staging = try await service.stage(update)
                do {
                    guard !hasPendingEdits() else {
                        alert(U("Save your work first"), U("Save or undo your filename drafts before installing."))
                        try? FileManager.default.removeItem(at: staging.deletingLastPathComponent())
                        return
                    }
                    try await install(staging, build: update.manifest.build, notes: notes)
                } catch {
                    try? FileManager.default.removeItem(at: staging.deletingLastPathComponent())
                    throw error
                }
            } catch {
                alert(U("Update unavailable"), error.localizedDescription)
            }
        }
    }

    private func install(_ package: URL, build: Int, notes: String) async throws {
        let installer = URL(fileURLWithPath: "/System/Library/CoreServices/Installer.app", isDirectory: true)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        // Persist before handing off: Installer may promptly run its preinstall
        // script, which closes nameflow. The app must not terminate itself here.
        UserDefaults.standard.set(["build": String(build), "notes": notes, "package": package.path], forKey: pendingKey)
        UserDefaults.standard.synchronize()
        _ = try await NSWorkspace.shared.open([package], withApplicationAt: installer, configuration: configuration)
    }

    private func alert(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.runModal()
    }
}
