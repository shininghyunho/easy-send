import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  // 권한을 얻어 쓰고 있는 저장 폴더
  private var openedFolder: URL?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    FlutterMethodChannel(
      name: "easy_send/native", binaryMessenger: flutterViewController.engine.binaryMessenger
    ).setMethodCallHandler { [weak self] call, result in
      let args = call.arguments as? [String: String] ?? [:]
      do {
        switch call.method {
        case "createFolderBookmark":
          let bookmark = try URL(fileURLWithPath: args["path"]!, isDirectory: true)
            .bookmarkData(options: .withSecurityScope)
          result(bookmark.base64EncodedString())
        case "openFolderBookmark":
          result(try self?.openFolder(bookmark: args["bookmark"]!))
        default:
          result(FlutterMethodNotImplemented)
        }
      } catch {
        result(FlutterError(code: "bookmark_failed", message: "\(error)", details: nil))
      }
    }

    super.awakeFromNib()
  }

  // 샌드박스 앱은 다시 켜면 고른 폴더의 권한을 잃는다. 보관해 둔 북마크로 권한을 되찾는다.
  private func openFolder(bookmark: String) throws -> String {
    guard let data = Data(base64Encoded: bookmark) else {
      throw CocoaError(.fileReadCorruptFile)
    }
    var isStale = false
    let url = try URL(
      resolvingBookmarkData: data, options: .withSecurityScope, bookmarkDataIsStale: &isStale)
    guard url.startAccessingSecurityScopedResource() else {
      throw CocoaError(.fileReadNoPermission)
    }
    openedFolder?.stopAccessingSecurityScopedResource()
    openedFolder = url
    return url.path
  }
}
