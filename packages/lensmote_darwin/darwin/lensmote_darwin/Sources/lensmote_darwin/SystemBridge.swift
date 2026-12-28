#if os(iOS)
  import Flutter
  import Photos
  import UIKit
#else
  import AppKit
  import FlutterMacOS
#endif
import Foundation

/// Small platform services: preferences, saving photos and keeping the screen on.
final class SystemBridge {
  private static let settingsKey = "lensmote.settings"
  #if os(macOS)
    private var activity: NSObjectProtocol?
  #endif

  init(messenger: FlutterBinaryMessenger) {
    FlutterMethodChannel(name: "lensmote/system", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in self?.handle(call, result) }
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    switch call.method {
    case "readPreferences":
      result(UserDefaults.standard.string(forKey: Self.settingsKey))
    case "writePreferences":
      UserDefaults.standard.set(call.arguments as? String, forKey: Self.settingsKey)
      result(nil)
    case "keepAwake":
      keepAwake(call.arguments as? Bool ?? false)
      result(nil)
    case "saveMedia":
      guard let name: String = call.argument("name"),
        let data: FlutterStandardTypedData = call.argument("data")
      else { return result(FlutterError(code: "save", message: "Nothing to save", details: nil)) }
      save(data.data, name: name) { error in
        DispatchQueue.main.async {
          result(error.map { FlutterError(code: "save", message: $0, details: nil) })
        }
      }
    case "listMedia":
      work(result) { try MediaFolder.list() }
    case "loadMedia":
      let id: String = call.argument("id") ?? ""
      let edge: Int = call.argument("edge") ?? 512
      work(result) { FlutterStandardTypedData(bytes: try MediaFolder.load(id, edge: edge)) }
    case "deleteMedia":
      let id = call.arguments as? String ?? ""
      work(result) {
        try MediaFolder.delete(id)
        return nil
      }
    case "shareMedia":
      share(call.arguments as? String ?? "")
      result(nil)
    case "useWifi", "releaseWifi":
      // Apple systems already route local addresses over Wi-Fi without internet access.
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// Runs slow file work in the background and answers on the main thread.
  private func work(_ result: @escaping FlutterResult, _ action: @escaping () throws -> Any?) {
    DispatchQueue.global(qos: .userInitiated).async {
      let answer = Result { try action() }
      DispatchQueue.main.async {
        switch answer {
        case .success(let value): result(value)
        case .failure(let error):
          result(FlutterError(code: "media", message: error.localizedDescription, details: nil))
        }
      }
    }
  }

  #if os(iOS)
    private func keepAwake(_ on: Bool) {
      UIApplication.shared.isIdleTimerDisabled = on
    }

    /// Keeps a copy for Lensmote's own gallery and adds the photo to the Photos app.
    private func save(_ data: Data, name: String, _ done: @escaping (String?) -> Void) {
      DispatchQueue.global(qos: .userInitiated).async {
        do { try MediaFolder.save(data, name: name) } catch {
          return done(error.localizedDescription)
        }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
          guard status == .authorized || status == .limited else {
            return done("Lensmote is not allowed to add photos")
          }
          PHPhotoLibrary.shared().performChanges {
            let options = PHAssetResourceCreationOptions()
            options.originalFilename = name
            PHAssetCreationRequest.forAsset()
              .addResource(with: .photo, data: data, options: options)
          } completionHandler: { saved, error in
            done(saved ? nil : error?.localizedDescription ?? "Photos refused the file")
          }
        }
      }
    }

    private func share(_ id: String) {
      let window = UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first(where: \.isKeyWindow)
      guard let file = try? MediaFolder.file(id), var top = window?.rootViewController else { return }
      while let next = top.presentedViewController { top = next }
      let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
      // An iPad shows the sheet as a popover, which needs a place to point at.
      sheet.popoverPresentationController?.sourceView = top.view
      sheet.popoverPresentationController?.sourceRect = CGRect(
        x: top.view.bounds.midX, y: top.view.bounds.maxY - 80, width: 0, height: 0)
      top.present(sheet, animated: true)
    }
  #else
    private func keepAwake(_ on: Bool) {
      if let activity { ProcessInfo.processInfo.endActivity(activity) }
      activity =
        on
        ? ProcessInfo.processInfo.beginActivity(
          options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Camera monitor") : nil
    }

    private func save(_ data: Data, name: String, _ done: @escaping (String?) -> Void) {
      DispatchQueue.global(qos: .userInitiated).async {
        do {
          try MediaFolder.save(data, name: name)
          done(nil)
        } catch {
          done(error.localizedDescription)
        }
      }
    }

    private func share(_ id: String) {
      guard let file = try? MediaFolder.file(id) else { return }
      NSWorkspace.shared.activateFileViewerSelecting([file])
    }
  #endif
}
