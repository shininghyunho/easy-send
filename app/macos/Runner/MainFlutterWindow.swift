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
        case "showWindow":
          self?.show()
          result(nil)
        default:
          result(FlutterMethodNotImplemented)
        }
      } catch {
        result(FlutterError(code: "bookmark_failed", message: "\(error)", details: nil))
      }
    }

    super.awakeFromNib()
  }

  // 사용자가 다른 앱에 입력 중일 수 있어, 키보드 입력은 가져오지 않고 창만 앞으로 꺼낸다.
  private func show() {
    NSApp.unhideWithoutActivation()
    if isMiniaturized { deminiaturize(nil) }
    orderFrontRegardless()
    // 창이 다른 데스크탑에 있으면 앞으로 꺼내도 보이지 않으므로 Dock 아이콘으로도 알린다
    NSApp.requestUserAttention(.informationalRequest)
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
