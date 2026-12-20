import Flutter
import UIKit
import UserNotifications
import LocalAuthentication
import Security
import Vision

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Lets flutter_local_notifications see taps on notifications (opens the "What was this?" screen).
    UNUserNotificationCenter.current().delegate = self
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "PaisaVaultSms") {
      SmsChannel.register(messenger: registrar.messenger())
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "PaisaVaultFiles") {
      FileGuard.register(messenger: registrar.messenger())
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "PaisaVaultBioKey") {
      BioKey.register(messenger: registrar.messenger())
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "PaisaVaultDisplay") {
      DisplayChannel.register(messenger: registrar.messenger())
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "PaisaVaultStorage") {
      StorageChannel.register(messenger: registrar.messenger())
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "PaisaVaultVision") {
      VisionText.register(messenger: registrar.messenger())
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "PaisaVaultScreen") {
      ScreenGuard.register(messenger: registrar.messenger())
    }
  }
}

/// Keeps the whole app out of screenshots and screen recordings, and covers it with a blur
/// whenever it is not active, so the app switcher never shows card details.
///
/// Apple has no official way to block a screenshot. The shield below uses the way a secure text
/// field (a password box) is drawn: its content is left out of screenshots and recordings. The
/// app's window is hosted inside such a field's layer, so the whole screen is left out. It is
/// not documented by Apple and a later iOS could change it, so the blur cover stays as a
/// second layer of protection. Debug builds are left open so store screenshots can be taken.
final class ScreenGuard {
  #if DEBUG
  private static var protected = false
  #else
  private static var protected = true
  #endif
  private static var cover: UIView?
  private static var shielded = false

  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "paisa_vault/screen", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      if call.method == "setProtected" {
        #if DEBUG
        protected = (call.arguments as? Bool) ?? false
        #endif
        if !protected { hide() } else if UIScreen.main.isCaptured { show() }
        result(nil)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
    let nc = NotificationCenter.default
    nc.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { _ in
      if protected { show() }
    }
    nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
      #if !DEBUG
      installShield()
      #endif
      if !(protected && UIScreen.main.isCaptured) { hide() }
    }
    // A screen recording or mirroring started while a protected page is open: cover it.
    nc.addObserver(forName: UIScreen.capturedDidChangeNotification, object: nil, queue: .main) { _ in
      if protected && UIScreen.main.isCaptured { show() }
      else if UIApplication.shared.applicationState == .active { hide() }
    }
  }

  /// Once, when the window exists: host the window in a secure text field's layer.
  private static func installShield() {
    guard !shielded, let window = keyWindow() else { return }
    shielded = true
    let field = UITextField()
    field.isUserInteractionEnabled = false
    field.isSecureTextEntry = true
    field.translatesAutoresizingMaskIntoConstraints = false
    window.addSubview(field)
    // The field fills the whole window, so the window's layer keeps its own position when it
    // moves inside the field (a small centred field pushed the app to the bottom right).
    NSLayoutConstraint.activate([
      field.leadingAnchor.constraint(equalTo: window.leadingAnchor),
      field.trailingAnchor.constraint(equalTo: window.trailingAnchor),
      field.topAnchor.constraint(equalTo: window.topAnchor),
      field.bottomAnchor.constraint(equalTo: window.bottomAnchor),
    ])
    window.layoutIfNeeded()
    window.layer.superlayer?.addSublayer(field.layer)
    // The layer that draws the field's content: named "canvas" in the system's own type, found by
    // name because its position among the sublayers differs between iOS versions.
    let canvas = field.layer.sublayers?.first { layer in
      guard let owner = layer.delegate else { return false }
      return String(describing: type(of: owner)).lowercased().contains("canvas")
    } ?? field.layer.sublayers?.last
    // Safety check: if the hosting layer is not exactly the size of the window, do nothing
    // rather than risk showing the app in the wrong place. The blur cover still protects it.
    field.layoutIfNeeded()
    guard let host = canvas, host.bounds.size == window.bounds.size, host.frame.origin == .zero else {
      field.layer.removeFromSuperlayer()
      field.removeFromSuperview()
      return
    }
    host.addSublayer(window.layer)
  }

  private static func keyWindow() -> UIWindow? {
    UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }
      .first { $0.isKeyWindow }
  }

  private static func show() {
    guard cover == nil, let window = keyWindow() else { return }
    let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
    blur.frame = window.bounds
    blur.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    window.addSubview(blur)
    cover = blur
  }

  private static func hide() {
    cover?.removeFromSuperview()
    cover = nil
  }
}

/// Keeps the app's folder out of iCloud and iTunes backups.
final class FileGuard {
  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "paisa_vault/files", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "excludeFromBackup", let path = call.arguments as? String else {
        result(FlutterMethodNotImplemented)
        return
      }
      var url = URL(fileURLWithPath: path)
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      do {
        try url.setResourceValues(values)
        result(nil)
      } catch {
        result(FlutterError(code: "exclude_failed", message: nil, details: nil))
      }
    }
  }
}

/// The biometric copy of the vault key, kept in a Keychain item that the Secure Enclave guards.
/// Reading it makes iOS ask for Face ID or fingerprint. The access control is
/// `.biometryCurrentSet`, so adding a new face or fingerprint makes the item unusable, and
/// "this device only" keeps it out of backups and other phones. Needs a passcode on the phone.
final class BioKey {
  private static let service = "com.paisavault.vault.bio"
  private static let account = "vault-key"

  private static func baseQuery() -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
  }

  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "paisa_vault/bio_key", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "exists":
        result(exists())
      case "save":
        guard let b64 = call.arguments as? String, let data = Data(base64Encoded: b64) else {
          result(FlutterError(code: "bio_key", message: "bad key", details: nil))
          return
        }
        result(save(data) ? nil : FlutterError(code: "bio_key", message: "not saved", details: nil))
      case "read":
        read(reason: (call.arguments as? String) ?? "Open the private vault", result: result)
      case "delete":
        SecItemDelete(baseQuery() as CFDictionary)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// True when the item is there. No prompt: the lookup is told not to ask for biometrics.
  private static func exists() -> Bool {
    let context = LAContext()
    context.interactionNotAllowed = true
    var q = baseQuery()
    q[kSecUseAuthenticationContext as String] = context
    q[kSecReturnAttributes as String] = true
    let status = SecItemCopyMatching(q as CFDictionary, nil)
    return status == errSecSuccess || status == errSecInteractionNotAllowed
  }

  private static func save(_ key: Data) -> Bool {
    SecItemDelete(baseQuery() as CFDictionary)
    var error: Unmanaged<CFError>?
    guard let access = SecAccessControlCreateWithFlags(
      nil,
      kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,
      .biometryCurrentSet,
      &error
    ) else { return false }
    var q = baseQuery()
    q[kSecValueData as String] = key
    q[kSecAttrAccessControl as String] = access
    return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
  }

  private static func read(reason: String, result: @escaping FlutterResult) {
    DispatchQueue.global(qos: .userInitiated).async {
      let context = LAContext()
      context.localizedReason = reason
      var q = baseQuery()
      q[kSecReturnData as String] = true
      q[kSecUseAuthenticationContext as String] = context
      var item: CFTypeRef?
      let status = SecItemCopyMatching(q as CFDictionary, &item)
      DispatchQueue.main.async {
        if status == errSecSuccess, let data = item as? Data {
          result(data.base64EncodedString())
        } else {
          result(nil)
        }
      }
    }
  }
}

/// Free storage, so the model download can say "not enough space" before it starts.
final class StorageChannel {
  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "paisa_vault/storage", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      if call.method == "freeBytes" {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        result(values?.volumeAvailableCapacityForImportantUsage)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

/// Keeps the screen on while the model downloads, so the download is not interrupted.
final class DisplayChannel {
  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "paisa_vault/display", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      if call.method == "keepAwake" {
        UIApplication.shared.isIdleTimerDisabled = (call.arguments as? Bool) ?? false
        result(nil)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

/// Reads the text in a card photo with Apple's own Vision framework. It runs on the phone, uses
/// no Google code and opens no network connection. The photo arrives as bytes and is never
/// written to disk here. Language correction is off, because card numbers are not words.
final class VisionText {
  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "paisa_vault/vision", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "recognise", let data = call.arguments as? FlutterStandardTypedData else {
        result(FlutterMethodNotImplemented)
        return
      }
      DispatchQueue.global(qos: .userInitiated).async {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        let handler = VNImageRequestHandler(data: data.data, options: [:])
        do {
          try handler.perform([request])
          let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
          DispatchQueue.main.async { result(lines) }
        } catch {
          DispatchQueue.main.async {
            result(FlutterError(code: "vision_failed", message: nil, details: nil))
          }
        }
      }
    }
  }
}
