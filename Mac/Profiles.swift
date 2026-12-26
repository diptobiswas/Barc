import CryptoKit
import Foundation
import Security

/// Only the host knows a profile's file and key. A profile contains
/// expiring cookies, localStorage and committed IndexedDB images.
final class SiteVault {
  enum Problem: Error { case key, size, data, unavailable }
  private static let testKey = SymmetricKey(size: .bits256)
  private let file: URL
  private let label: String

  init(workspace: URL, profile: Int) {
    let base = workspace.deletingPathExtension().lastPathComponent
    file = workspace.deletingLastPathComponent().appendingPathComponent("Profiles", isDirectory: true)
      .appendingPathComponent("\(base)-\(profile).sealed")
    label = "com.dipto.studio.barc.sites.\(base).\(profile)"
  }

  private func key(create: Bool) throws -> SymmetricKey {
    if fixture {
      let parent = file.deletingLastPathComponent().deletingLastPathComponent()
      guard parent.lastPathComponent.hasPrefix("barc-check-"),
            ["/tmp", "/private/tmp"].contains(parent.deletingLastPathComponent().standardizedFileURL.path)
      else { throw Problem.key }
      // All fixtures use an ephemeral in-process key. Never touch the login keychain in tests.
      return Self.testKey
    }
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "Barc Website Data",
      kSecAttrAccount as String: label,
      kSecAttrSynchronizable as String: false,
    ]
    var find = query
    find[kSecMatchLimit as String] = kSecMatchLimitOne
    find[kSecReturnData as String] = true
    var value: CFTypeRef?
    let status = SecItemCopyMatching(find as CFDictionary, &value)
    if status == errSecSuccess, let data = value as? Data, data.count == 32 {
      return SymmetricKey(data: data)
    }
    guard create, status == errSecItemNotFound else { throw Problem.key }
    let fresh = SymmetricKey(size: .bits256)
    var insert = query
    insert[kSecValueData as String] = fresh.withUnsafeBytes { Data($0) }
    insert[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    let result = SecItemAdd(insert as CFDictionary, nil)
    if result == errSecDuplicateItem { return try key(create: false) }
    guard result == errSecSuccess else { throw Problem.key }
    return fresh
  }

  var exists: Bool { FileManager.default.fileExists(atPath: file.path) }
  func read() throws -> String? {
    guard exists else { return nil }
    let meta = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
    guard meta.isRegularFile == true, meta.isSymbolicLink != true, let size = meta.fileSize,
      size <= 16_777_216 + 64 else { throw Problem.size }
    let box = try AES.GCM.SealedBox(combined: Data(contentsOf: file))
    let plain = try AES.GCM.open(box, using: key(create: false), authenticating: Data(label.utf8))
    guard let text = String(data: plain, encoding: .utf8) else { throw Problem.data }
    return text
  }
  func write(_ snapshot: Object) throws {
    guard (snapshot["version"] as? Int) == 1,
      let cookies = snapshot["cookies"] as? [Any],
      let storage = snapshot["storage"] as? [Any],
      let databases = snapshot["databases"] as? [Any] else { throw Problem.data }
    if cookies.isEmpty && storage.isEmpty && databases.isEmpty && !exists { return }
    let data = try JSONSerialization.data(withJSONObject: snapshot, options: [.withoutEscapingSlashes])
    guard data.count <= 16_777_216 else { throw Problem.size }
    let key = try key(create: !exists)
    guard let sealed = try AES.GCM.seal(data, using: key, authenticating: Data(label.utf8)).combined
    else { throw Problem.data }
    let directory = file.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    try sealed.write(to: file, options: .atomic)
    if fixture { fputs("VAULT wrote \(file.lastPathComponent)\n", stderr) }
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
  }
  func clear() throws {
    if exists { try FileManager.default.removeItem(at: file) }
  }
}

final class SiteSession {
  weak var engine: Engine?
  let vault: SiteVault
  var notice: ((String) -> Void)?
  private var work: DispatchWorkItem?
  private(set) var failed = false
  private(set) var restored = false
  private var saving = false
  private var dirty = false
  private var stopped = false
  private var revision = 0
  init(_ engine: Engine, vault: SiteVault) {
    self.engine = engine
    self.vault = vault
  }

  func restore() {
    do {
      guard let text = try vault.read() else { restored = true; return }
      engine?.send("resumeSites", ["text": text]) { [weak self] response in
        guard let self else { return }
        guard response["error"] == nil else { self.blocked(); return }
        self.restored = true
      }
    } catch { blocked() }
  }
  func blocked() {
    failed = true
    notice?("Saved website data is unavailable. Barc will keep the original file unchanged.")
  }
  func changed() {
    guard !failed, !stopped else { return }
    revision += 1
    dirty = true
    work?.cancel()
    let next = DispatchWorkItem { [weak self] in self?.checkpoint() }
    work = next
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: next)
  }

  func checkpoint() {
    guard let engine, !engine.failed, dirty, restored, !failed, !saving, !stopped else { return }
    saving = true
    let at = revision
    engine.send("saveSites") { [weak self] result in
      guard let self, !self.stopped else { return }
      self.saving = false
      guard result["error"] == nil else {
        self.notice?("Website data could not be saved. The previous copy is preserved.")
        self.failed = true
        return
      }
      do {
        try self.vault.write(result)
        self.dirty = self.revision != at
        if self.dirty { self.checkpoint() }
      } catch {
        if fixture { fputs("VAULT failed \(String(describing: error))\n", stderr) }
        self.blocked()
      }
    }
  }
  func finish() {
    guard !stopped else { return }
    work?.cancel()
    checkpoint()
    // On termination service only this run loop until the pending export
    // replies. Never clobber a known good file on error or timeout.
    let deadline = Date().addingTimeInterval(2)
    while saving && Date() < deadline && engine?.failed == false {
      _ = RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.015))
    }
    stopped = true
  }
}
