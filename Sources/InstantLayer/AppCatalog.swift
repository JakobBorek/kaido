import AppKit
import Foundation
import Synchronization
import WingsuitCore

/// The parts of the system the catalog touches, so tests never launch or quit anything.
protocol AppWorkspace: Sendable {
  func launch(_ url: URL) async throws -> AppInfo
  func frontmostPID() async -> Int32?
  func quit(bundleID: String?, url: URL) async -> Bool
  func quitAll(except kept: [AppCandidate]) async -> (closed: [String], open: [String])
  func open(_ url: URL) async -> Bool
}

/// Finds and opens apps. The index is read from disk in the background and kept up to date.
public final class AppCatalog: AppCataloging {
  private let index = Mutex(AppIndex([]))
  private let workspace: any AppWorkspace
  private let folders: [URL]
  private let watchers = Mutex<[any DispatchSourceFileSystemObject]>([])
  private let pendingRefresh = Mutex<Task<Void, Never>?>(nil)

  public convenience init() {
    let home = FileManager.default.homeDirectoryForCurrentUser
    self.init(
      workspace: SystemWorkspace(),
      folders: [
        URL(filePath: "/Applications"), URL(filePath: "/System/Applications"),
        URL(filePath: "/System/Applications/Utilities"),
        home.appending(path: "Applications"), URL(filePath: "/System/Library/CoreServices"),
      ])
    Task(priority: .userInitiated) {
      await self.refresh()
      self.watchFolders()
    }
  }

  init(workspace: any AppWorkspace, folders: [URL]) {
    self.workspace = workspace
    self.folders = folders
  }

  deinit {
    for watcher in watchers.withLock({ $0 }) { watcher.cancel() }
  }

  public func resolve(_ name: String) -> AppCandidate? { index.withLock { $0 }.resolve(name) }

  public func installedApps() -> [AppCandidate] { index.withLock { $0.apps } }

  @discardableResult
  public func open(_ app: AppCandidate) async throws -> AppInfo {
    var info: AppInfo
    do {
      info = try await workspace.launch(app.url)
    } catch {
      throw AppLaunchError.failed("\(app.name) couldn't be opened: \(error.localizedDescription)")
    }
    info.name = app.name
    let deadline = MonotonicTime.now() + .seconds(2)
    while await workspace.frontmostPID() != info.pid, .now() < deadline {
      try await Task.sleep(for: .milliseconds(10))
    }
    return info
  }

  public func quit(_ app: AppCandidate) async throws {
    guard await workspace.quit(bundleID: app.bundleID, url: app.url) else {
      throw AppLaunchError.failed("\(app.name) isn't running.")
    }
  }

  public func quitAll(except kept: [AppCandidate]) async -> (closed: [String], open: [String]) {
    await workspace.quitAll(except: kept)
  }

  public func openURL(_ url: URL) async throws {
    // Other schemes can start apps or run things, so they aren't opened from here.
    guard let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) else {
      throw AppLaunchError.failed("Only web and mail addresses can be opened directly.")
    }
    guard await workspace.open(url) else {
      throw AppLaunchError.failed("The address couldn't be opened.")
    }
  }

  public func refresh() async {
    let folders = folders
    let apps = await Task.detached(priority: .utility) { AppScanner.scan(folders) }.value
    let fresh = AppIndex(apps)
    index.withLock { $0 = fresh }
  }

  /// Installing or removing an app changes its folder.
  private func watchFolders() {
    for folder in folders {
      let descriptor = Darwin.open(folder.path, O_EVTONLY)
      guard descriptor >= 0 else { continue }
      let source = DispatchSource.makeFileSystemObjectSource(
        fileDescriptor: descriptor, eventMask: [.write, .rename], queue: .global(qos: .utility))
      source.setEventHandler { [weak self] in self?.scheduleRefresh() }
      source.setCancelHandler { close(descriptor) }
      source.resume()
      watchers.withLock { $0.append(source) }
    }
  }

  /// Installers touch the folder many times. One refresh, once it's quiet, is enough.
  private func scheduleRefresh() {
    let task = Task(priority: .utility) { [weak self] in
      try? await Task.sleep(for: .seconds(2))
      if !Task.isCancelled { await self?.refresh() }
    }
    pendingRefresh.withLock { pending in
      pending?.cancel()
      pending = task
    }
  }
}

enum AppScanner {
  /// Apps directly in the folders or one level down, as in `/Applications/Adobe Photoshop 2026`.
  static func scan(_ folders: [URL]) -> [AppIndex.App] {
    var seen: Set<String> = []
    return folders.flatMap { folder -> [AppIndex.App] in
      // CoreServices is full of helpers. Finder is the one people open.
      if folder.lastPathComponent == "CoreServices" {
        return [app(at: folder.appending(path: "Finder.app"))].compactMap { $0 }
      }
      return contents(of: folder).flatMap { item -> [URL] in
        if item.pathExtension == "app" { return [item] }
        return contents(of: item).filter { $0.pathExtension == "app" }
      }.compactMap(app)
    }.filter { seen.insert($0.candidate.bundleID ?? $0.candidate.url.path).inserted }
  }

  private static func contents(of folder: URL) -> [URL] {
    (try? FileManager.default.contentsOfDirectory(
      at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
  }

  private static func app(at url: URL) -> AppIndex.App? {
    let plist = url.appending(path: "Contents/Info.plist")
    guard let data = try? Data(contentsOf: plist),
      let info = try? PropertyListSerialization.propertyList(from: data, format: nil)
        as? [String: Any]
    else { return nil }
    let file = url.deletingPathExtension().lastPathComponent
    let localized = FileManager.default.displayName(atPath: url.path).replacing(".app", with: "")
    let names = [
      localized, file, info["CFBundleDisplayName"] as? String, info["CFBundleName"] as? String,
    ].compactMap { $0 }.filter { !$0.isEmpty }
    return AppIndex.App(
      candidate: AppCandidate(
        name: localized.isEmpty ? file : localized, bundleID: info["CFBundleIdentifier"] as? String,
        url: url),
      names: names)
  }
}

struct SystemWorkspace: AppWorkspace {
  func launch(_ url: URL) async throws -> AppInfo {
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = true
    let app = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    return AppInfo(
      bundleID: app.bundleIdentifier, name: app.localizedName ?? "", pid: app.processIdentifier)
  }

  func frontmostPID() async -> Int32? {
    NSWorkspace.shared.frontmostApplication?.processIdentifier
  }

  func quit(bundleID: String?, url: URL) async -> Bool {
    let running = NSWorkspace.shared.runningApplications.filter {
      $0.bundleURL == url || (bundleID != nil && $0.bundleIdentifier == bundleID)
    }
    return running.map { $0.terminate() }.contains(true)
  }

  func quitAll(except kept: [AppCandidate]) async -> (closed: [String], open: [String]) {
    let apps = NSWorkspace.shared.runningApplications.filter { app in
      app.activationPolicy == .regular && app.processIdentifier != getpid()
        && app.bundleIdentifier != "com.apple.finder"
        && !kept.contains { $0.bundleID == app.bundleIdentifier || $0.url == app.bundleURL }
    }
    for app in apps { app.terminate() }
    // Most are gone within a second. Whoever has unsaved work asks and stays.
    let end = ContinuousClock.now + .seconds(2)
    while apps.contains(where: { !$0.isTerminated }), ContinuousClock.now < end {
      try? await Task.sleep(for: .milliseconds(50))
    }
    let name = { (app: NSRunningApplication) in app.localizedName ?? "An app" }
    return (apps.filter(\.isTerminated).map(name), apps.filter { !$0.isTerminated }.map(name))
  }

  func open(_ url: URL) async -> Bool { NSWorkspace.shared.open(url) }
}
