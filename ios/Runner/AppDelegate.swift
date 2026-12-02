import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let controller = window?.rootViewController as? FlutterViewController {
      let channel = FlutterMethodChannel(name: "com.oviapp/exports", binaryMessenger: controller.binaryMessenger)
      channel.setMethodCallHandler { call, result in
        guard call.method == "shareFile", let args = call.arguments as? [String: Any],
              let name = args["name"] as? String, let data = args["bytes"] as? FlutterStandardTypedData else {
          result(FlutterMethodNotImplemented)
          return
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
          try data.data.write(to: url, options: .atomic)
          let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
          sheet.completionWithItemsHandler = { _, _, _, _ in
            try? FileManager.default.removeItem(at: url)
            result(nil)
          }
          controller.present(sheet, animated: true)
        } catch {
          result(FlutterError(code: "SHARE_FAILED", message: "No se pudo preparar el archivo.", details: nil))
        }
      }
    }
  }
}
