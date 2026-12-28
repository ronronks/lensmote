import CoreGraphics
import Foundation
import ImageIO

/// The photos Lensmote received: Pictures/Lensmote on a Mac, the app's documents on iPhone and iPad.
enum MediaFolder {
  private static func folder() throws -> URL {
    #if os(iOS)
      let parent = FileManager.SearchPathDirectory.documentDirectory
    #else
      let parent = FileManager.SearchPathDirectory.picturesDirectory
    #endif
    let files = FileManager.default
    let folder = try files.url(for: parent, in: .userDomainMask, appropriateFor: nil, create: true)
      .appendingPathComponent("Lensmote", isDirectory: true)
    try files.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }

  /// The file behind an id from `list`. Drops any path, so an id cannot leave the folder.
  static func file(_ id: String) throws -> URL {
    let name = URL(fileURLWithPath: id).lastPathComponent
    guard !name.isEmpty, name != "/" else { throw CocoaError(.fileNoSuchFile) }
    return try folder().appendingPathComponent(name)
  }

  /// The camera restarts its numbering, so an earlier photo is never overwritten.
  static func save(_ data: Data, name: String) throws {
    let original = try file(name)
    let base = original.deletingPathExtension().lastPathComponent
    var target = original
    var copy = 2
    while FileManager.default.fileExists(atPath: target.path) {
      target = original.deletingLastPathComponent()
        .appendingPathComponent("\(base)-\(copy).\(original.pathExtension)")
      copy += 1
    }
    try data.write(to: target, options: .withoutOverwriting)
  }

  /// Newest first.
  static func list() throws -> [[String: Any]] {
    let keys: Set<URLResourceKey> = [.creationDateKey, .fileSizeKey, .isRegularFileKey]
    return try FileManager.default.contentsOfDirectory(
      at: folder(), includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles
    )
    .compactMap { file -> (Date, [String: Any])? in
      guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true
      else { return nil }
      let date = values.creationDate ?? .distantPast
      return (
        date,
        [
          "id": file.lastPathComponent,
          "name": file.lastPathComponent,
          "time": Int(date.timeIntervalSince1970 * 1000),
          "size": values.fileSize ?? 0,
        ]
      )
    }
    .sorted { $0.0 > $1.0 }
    .map(\.1)
  }

  /// The photo as a JPEG that fits in `edge` pixels, turned upright. Reads RAW and HEIF too.
  static func load(_ id: String, edge: Int) throws -> Data {
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: edge,
    ]
    let output = NSMutableData()
    guard let source = CGImageSourceCreateWithURL(try file(id) as CFURL, nil),
      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
      let target = CGImageDestinationCreateWithData(output, "public.jpeg" as CFString, 1, nil)
    else { throw CocoaError(.fileReadCorruptFile) }
    CGImageDestinationAddImage(target, image, nil)
    guard CGImageDestinationFinalize(target) else { throw CocoaError(.fileWriteUnknown) }
    return output as Data
  }

  static func delete(_ id: String) throws {
    #if os(iOS)
      try FileManager.default.removeItem(at: file(id))
    #else
      try FileManager.default.trashItem(at: file(id), resultingItemURL: nil)
    #endif
  }
}
