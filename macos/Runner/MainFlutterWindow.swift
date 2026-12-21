import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    registerBookmarkChannel(messenger: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }

  /// Security-scoped bookmarks let the sandboxed app re-open a folder the
  /// user picked in an earlier session.
  private func registerBookmarkChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "jump_player/bookmarks", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "create":
        guard let path = call.arguments as? String else {
          result(FlutterError(code: "bad_args", message: nil, details: nil))
          return
        }
        do {
          let data = try URL(fileURLWithPath: path).bookmarkData(
            options: .withSecurityScope,
            includingResourceValuesForKeys: nil,
            relativeTo: nil)
          result(data.base64EncodedString())
        } catch {
          result(FlutterError(
            code: "create_failed", message: error.localizedDescription, details: nil))
        }
      case "resolve":
        guard let b64 = call.arguments as? String,
          let data = Data(base64Encoded: b64)
        else {
          result(FlutterError(code: "bad_args", message: nil, details: nil))
          return
        }
        do {
          var stale = false
          let url = try URL(
            resolvingBookmarkData: data,
            options: .withSecurityScope,
            relativeTo: nil,
            bookmarkDataIsStale: &stale)
          // Access is kept for the rest of the app's lifetime on purpose.
          _ = url.startAccessingSecurityScopedResource()
          result(url.path)
        } catch {
          result(nil)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
