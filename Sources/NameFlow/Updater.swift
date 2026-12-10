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
    case authentication, response, signature, archive, location, unsupportedRelease

    var errorDescription: String? {
        switch self {
        case .authentication: U("Sign in to GitHub CLI with gh auth login and make sure your account can read the private nameflow repository.")
        case .response: U("GitHub could not provide the update. Try again later.")
        case .signature: U("The update signature could not be verified.")
        case .archive: U("The update package could not be verified or unpacked.")
        case .location: U("nameflow cannot replace the app in this folder. Check the folder’s Sharing & Permissions or download the latest ZIP.")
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
        guard let json = release.assets.first(where: { $0.name == "nameflow-update.json" }),
              let sig = release.assets.first(where: { $0.name == "nameflow-update.sig" }) else {
            throw UpdateError.unsupportedRelease
        }
        async let manifestData = asset(json, token: token)
        async let signatureData = asset(sig, token: token)
        let (data, signature) = try await (manifestData, signatureData)
        guard let keyData = Data(base64Encoded: publicKey),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
              key.isValidSignature(signature, for: data) else { throw UpdateError.signature }
        let manifest = try JSONDecoder().decode(UpdateManifest.self, from: data)
        guard release.tag_name == "v" + manifest.version,
              let archive = release.assets.first(where: { $0.name == manifest.asset }) else {
            throw UpdateError.unsupportedRelease
        }
        return manifest.build > build ? Available(manifest: manifest, asset: archive, authenticated: token != nil) : nil
    }

    func stage(_ update: Available, nextTo app: URL) async throws -> URL {
        let archive = try await asset(update.asset, token: update.authenticated ? token() : nil)
        let digest = SHA256.hash(data: archive).map { String(format: "%02x", $0) }.joined()
        guard digest == update.manifest.sha256 else { throw UpdateError.signature }
        let fm = FileManager.default
        let root = app.deletingLastPathComponent()
            .appendingPathComponent(".nameflow-update-\(UUID().uuidString)", isDirectory: true)
        do {
            // Probe real write access and stage on the destination filesystem.
            try fm.createDirectory(at: root, withIntermediateDirectories: false,
                                   attributes: [.posixPermissions: 0o700])
        } catch {
            throw NSError(domain: "NameFlow.Update", code: 1, userInfo: [
                NSLocalizedDescriptionKey: (UpdateError.location.errorDescription ?? "") + "\n" + error.localizedDescription
            ])
        }
        do {
            let zip = root.appendingPathComponent("update.zip")
            try archive.write(to: zip, options: .atomic)
            try run("/usr/bin/ditto", ["-x", "-k", zip.path, root.path])
            try fm.removeItem(at: zip)
            let stagedApp = root.appendingPathComponent("nameflow.app", isDirectory: true)
            guard let bundle = Bundle(url: stagedApp),
                  bundle.bundleIdentifier == "local.personal.nameflow",
                  bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String == String(update.manifest.build),
                  bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == update.manifest.version else {
                throw UpdateError.archive
            }
            try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", stagedApp.path])
            return stagedApp
        } catch {
            try? fm.removeItem(at: root)
            throw error
        }
    }

    private func run(_ executable: String, _ args: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw UpdateError.archive }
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
              let installedBuild = pending["build"] as? String,
              let notes = pending["notes"] as? String else { return }
        UserDefaults.standard.removeObject(forKey: pendingKey)
        let status = (pending["status"] as? String).map { URL(fileURLWithPath: $0) }
        defer {
            if let status { try? FileManager.default.removeItem(at: status.deletingLastPathComponent()) }
        }
        if installedBuild == Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
            alert(U("nameflow was updated"), notes)
        } else {
            let detail = status.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
            alert(U("Update could not be installed"),
                  [U("The previous version is still available."), detail].compactMap { $0 }.joined(separator: "\n"))
        }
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
                let destination = Bundle.main.bundleURL
                if destination.pathComponents.contains("AppTranslocation") {
                    showTranslocationRecovery()
                    return
                }
                let notes = update.manifest.notes[CoreLocalization.language]
                    ?? update.manifest.notes["en"] ?? ""
                let dialog = NSAlert()
                dialog.messageText = "nameflow \(update.manifest.version)"
                dialog.informativeText = [U("nameflow will quit to install the update and reopen automatically."), notes].joined(separator: "\n\n")
                dialog.addButton(withTitle: U("Install and restart"))
                dialog.addButton(withTitle: U("Later"))
                guard dialog.runModal() == .alertFirstButtonReturn else { return }
                guard !hasPendingEdits() else {
                    alert(U("Save your work first"), U("Save or undo your filename drafts before installing."))
                    return
                }
                let staging = try await service.stage(update, nextTo: destination)
                do {
                    guard !hasPendingEdits() else {
                        alert(U("Save your work first"), U("Save or undo your filename drafts before installing."))
                        try? FileManager.default.removeItem(at: staging.deletingLastPathComponent())
                        return
                    }
                    try install(staging, into: destination, build: update.manifest.build, notes: notes)
                } catch {
                    try? FileManager.default.removeItem(at: staging.deletingLastPathComponent())
                    throw error
                }
            } catch {
                alert(U("Update unavailable"), error.localizedDescription)
            }
        }
    }

    private func install(_ staging: URL, into destination: URL, build: Int, notes: String) throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("nameflow-installer-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let helper = work.appendingPathComponent("UpdateInstaller")
        do {
            try fm.copyItem(at: destination.appendingPathComponent("Contents/Helpers/UpdateInstaller"), to: helper)
            let process = Process()
            process.executableURL = helper
            process.arguments = [String(ProcessInfo.processInfo.processIdentifier), destination.path, staging.path, work.path]
            UserDefaults.standard.set(["build": String(build), "notes": notes,
                                       "status": work.appendingPathComponent("status").path], forKey: pendingKey)
            UserDefaults.standard.synchronize()
            try process.run()
            NSApp.terminate(nil)
        } catch {
            UserDefaults.standard.removeObject(forKey: pendingKey)
            try? fm.removeItem(at: work)
            throw error
        }
    }

    private func showTranslocationRecovery() {
        let dialog = NSAlert()
        dialog.messageText = U("macOS opened a read-only copy of nameflow")
        dialog.informativeText = U("Quit nameflow, then use Finder to move the app out of Applications and back. Open it again directly from Applications in Finder. You can also download the latest ZIP.")
        dialog.addButton(withTitle: U("OK"))
        dialog.addButton(withTitle: U("Open Releases"))
        if dialog.runModal() == .alertSecondButtonReturn,
           let url = URL(string: "https://github.com/" + updateRepository + "/releases/latest") {
            NSWorkspace.shared.open(url)
        }
    }

    private func alert(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.runModal()
    }
}
