import AppKit
import CoreServices
import Darwin
import UniformTypeIdentifiers

/// Only explicit chooser results reach this path. Never send absolute paths
/// or let the page ask the engine to open an arbitrary filesystem name.
enum PickedFiles {
  enum Failure: Error { case regularFilesOnly, tooLarge, noFiles }
  static func encode(_ urls: [URL]) throws -> [String] {
    guard (1...64).contains(urls.count) else { throw Failure.noFiles }
    var quota = 16 * 1024 * 1024
    var values = [String]()
    for url in urls {
      let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
      guard fd >= 0 else { throw Failure.regularFilesOnly }
      let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
      defer { try? handle.close() }
      var info = stat()
      guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_size >= 0
      else { throw Failure.regularFilesOnly }
      guard info.st_size <= quota else { throw Failure.tooLarge }
      let body = try handle.read(upToCount: quota + 1) ?? Data()
      guard body.count == info.st_size && body.count <= quota else { throw Failure.tooLarge }
      quota -= body.count
      let modified = String(max(0, info.st_mtimespec.tv_sec * 1000 + info.st_mtimespec.tv_nsec / 1_000_000))
      values += [url.lastPathComponent, UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "",
                 modified, body.base64EncodedString()]
    }
    return values
  }
}

struct Transfer: Identifiable {
  let id: String, name: String, source: String
  var received = 0, total = 0
  var fraction: Double? { total > 0 ? min(1, Double(received) / Double(total)) : nil }
}

enum DownloadWriter {
  enum Failure: Error { case invalidFolder, invalidName, cannotSave }
  static func write(_ bytes: Data, suggested: String, directory: URL, mark: Bool) throws -> URL {
    guard directory.isFileURL else { throw Failure.invalidFolder }
    let fd = open(directory.path, O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC | O_RDONLY)
    guard fd >= 0 else { throw Failure.invalidFolder }
    defer { Darwin.close(fd) }
    var file = suggested.precomposedStringWithCanonicalMapping
    file = String(file.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
    file = file.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "\\", with: "_")
      .replacingOccurrences(of: ":", with: "_").trimmingCharacters(in: .whitespacesAndNewlines)
    if file.isEmpty || file == "." || file == ".." { file = "download" }
    if file.hasPrefix(".") { file = "download" + file }
    while file.utf8.count > 230 { file.removeLast() }
    guard !file.isEmpty else { throw Failure.invalidName }
    let ext = (file as NSString).pathExtension
    let base = (file as NSString).deletingPathExtension
    for n in 0...999 {
      let name = n == 0 ? file : base + " (\(n))" + (ext.isEmpty ? "" : "." + ext)
      let out = openat(fd, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
      if out < 0 {
        if errno == EEXIST { continue }
        throw Failure.cannotSave
      }
      let url = directory.appendingPathComponent(name)
      let handle = FileHandle(fileDescriptor: out, closeOnDealloc: true)
      do {
        if mark {
          let properties: [String: Any] = [
            kLSQuarantineAgentNameKey as String: "Barc",
            kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload,
          ]
          try (url as NSURL).setResourceValue(properties, forKey: .quarantinePropertiesKey)
        }
        try handle.write(contentsOf: bytes)
        try handle.close()
        return url
      } catch {
        try? handle.close()
        _ = unlinkat(fd, name, 0)
        throw error
      }
    }
    throw Failure.cannotSave
  }
}

extension Store {
  var destination: URL {
    if let downloadDir { return downloadDir }
    if fixture { return URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads") }
    return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
  }
  func beginTransfer(_ packet: Object, engine: Engine) {
    guard let id = packet["guid"] as? String else { return }
    let source = packet["url"] as? String ?? ""
    let host = URL(string: source)?.host ?? "Web page"
    let name = packet["suggestedFilename"] as? String ?? "download"
    transfers[id] = Transfer(id: id, name: name, source: host)
    senders[id] = engine
  }
  func endTransfer(_ id: String) {
    transfers[id] = nil
    senders[id] = nil
  }
  func cancelTransfer(_ id: String) {
    senders[id]?.send("cancelDownload", ["text": id])
    endTransfer(id)
  }
  func handleTransfer(_ event: String, _ info: Object, engine: Engine) {
    guard let id = info["guid"] as? String else { return }
    if event == "Browser.downloadWillBegin" { beginTransfer(info, engine: engine); return }
    guard senders[id] === engine, let item = transfers[id] else { return }
    if event == "Browser.barcDownload" {
      endTransfer(id)
      guard let encoded = info["data"] as? String, let data = Data(base64Encoded: encoded) else {
        notice = "Barc couldn’t read the download."
        return
      }
      let folder = destination
      if fixture { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
      DispatchQueue.global(qos: .utility).async { [weak self] in
        let url = try? DownloadWriter.write(data, suggested: item.name, directory: folder, mark: !fixture)
        DispatchQueue.main.async {
          if let url { self?.savedDownload(url) }
          else { self?.notice = "Can’t save the file. Choose a download folder in Settings." }
        }
      }
    } else if event == "Browser.downloadProgress" {
      switch info["state"] as? String {
      case "completed":
        endTransfer(id)
        if let file = info["filePath"] as? String { savedDownload(URL(fileURLWithPath: file)) }
      case "canceled":
        endTransfer(id)
        notice = "Download canceled."
      default:
        transfers[id]?.received = info["receivedBytes"] as? Int ?? 0
        transfers[id]?.total = info["totalBytes"] as? Int ?? 0
      }
    }
  }
  func savedDownload(_ file: URL) {
    downloads.insert(file.path, at: 0)
    notice = "Downloaded “\(file.lastPathComponent)”"
  }
}
