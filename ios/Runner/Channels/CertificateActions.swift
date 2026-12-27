import Flutter
import SafariServices
import Security
import UIKit

final class CertificateActions: NSObject, UIDocumentPickerDelegate, SFSafariViewControllerDelegate {
    private enum SettingsDestination: String {
        case profile
        case trust
    }

    private let eventChannel: FlutterMethodChannel
    private var pendingExport: FlutterResult?
    private var exportDirectory: URL?
    private var profileBrowser: SFSafariViewController?
    private var profileDelivered = false
    private var profileDismissTimer: Timer?
    private var pendingSettingsReturn: SettingsDestination?
    private var settingsBackgrounded = false
    private var observers: [NSObjectProtocol] = []

    init(messenger: FlutterBinaryMessenger) {
        eventChannel = FlutterMethodChannel(
            name: "com.follow.clash/ios_certificate",
            binaryMessenger: messenger
        )
        super.init()
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.pendingSettingsReturn != nil else { return }
            self.settingsBackgrounded = true
        })
        observers.append(center.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self,
                  self.settingsBackgrounded,
                  let destination = self.pendingSettingsReturn else { return }
            self.pendingSettingsReturn = nil
            self.settingsBackgrounded = false
            self.eventChannel.invokeMethod(
                "settingsReturned",
                arguments: destination.rawValue
            )
        })
    }

    deinit {
        profileDismissTimer?.invalidate()
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "verifyRootCertificate":
            guard let arguments = call.arguments as? [String: Any],
                  let root = arguments["root"] as? FlutterStandardTypedData,
                  let leaf = arguments["leaf"] as? FlutterStandardTypedData,
                  let host = arguments["host"] as? String else {
                result(false)
                return
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let trusted = Self.verify(root: root.data, leaf: leaf.data, host: host)
                DispatchQueue.main.async { result(trusted) }
            }
        case "openCertificateProfile":
            DispatchQueue.main.async { [weak self] in
                self?.openProfile(call.arguments, result: result)
            }
        case "certificateProfileDelivered":
            DispatchQueue.main.async { [weak self] in
                self?.markProfileDelivered(result: result)
            }
        case "openCertificateSettings":
            DispatchQueue.main.async { [weak self] in
                guard let self else {
                    result(false)
                    return
                }
                self.openSettings(call.arguments, result: result)
            }
        case "exportRootCertificate":
            DispatchQueue.main.async { [weak self] in
                self?.export(call.arguments, result: result)
            }
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func openProfile(_ arguments: Any?, result: @escaping FlutterResult) {
        if let browser = profileBrowser {
            let stillPresented =
                browser.presentingViewController != nil &&
                browser.viewIfLoaded?.window != nil &&
                !browser.isBeingDismissed
            if stillPresented {
                result(false)
                return
            }
            clearProfileBrowser()
        }
        guard let raw = arguments as? String,
              let url = URL(string: raw), url.scheme == "http", url.host == "127.0.0.1",
              let port = url.port, port > 0, url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil, !url.path.isEmpty,
              url.pathExtension == "mobileconfig",
              var presenter = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive })?.windows
                .first(where: { $0.isKeyWindow })?.rootViewController else {
            result(false)
            return
        }
        while let presented = presenter.presentedViewController {
            presenter = presented
        }
        let browser = SFSafariViewController(url: url)
        browser.delegate = self
        profileBrowser = browser
        profileDelivered = false
        presenter.present(browser, animated: true) { [weak self] in
            let opened = self?.profileBrowser === browser
            if !opened {
                self?.clearProfileBrowser()
            }
            result(opened)
        }
    }

    func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
        if profileBrowser === controller {
            clearProfileBrowser()
            finishProfileDelivery()
        }
    }

    private func markProfileDelivered(result: @escaping FlutterResult) {
        profileDelivered = true
        if profileBrowser == nil {
            finishProfileDelivery()
            result(true)
            return
        }
        watchProfileDismissal()
        result(true)
    }

    private func watchProfileDismissal() {
        profileDismissTimer?.invalidate()
        let deadline = Date().addingTimeInterval(180)
        profileDismissTimer = Timer.scheduledTimer(
            withTimeInterval: 0.25,
            repeats: true
        ) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            guard Date() < deadline else {
                timer.invalidate()
                return
            }
            guard let browser = self.profileBrowser else {
                timer.invalidate()
                return
            }
            let dismissed =
                browser.presentingViewController == nil ||
                browser.viewIfLoaded?.window == nil ||
                browser.isBeingDismissed
            guard dismissed else { return }
            self.clearProfileBrowser()
            self.finishProfileDelivery()
        }
    }

    private func clearProfileBrowser() {
        profileDismissTimer?.invalidate()
        profileDismissTimer = nil
        profileBrowser = nil
    }

    private func finishProfileDelivery() {
        guard profileDelivered else { return }
        profileDelivered = false
        openSettings(.profile) { _ in }
    }

    private func openSettings(_ arguments: Any?, result: @escaping FlutterResult) {
        guard let raw = arguments as? String,
              let destination = SettingsDestination(rawValue: raw) else {
            result(false)
            return
        }
        openSettings(destination, result: result)
    }

    private func openSettings(
        _ destination: SettingsDestination,
        result: @escaping (Bool) -> Void
    ) {
        // Settings exposes no public deep link for downloaded profiles or certificate trust.
        var candidates: [String] = []
        switch destination {
        case .profile:
            if #available(iOS 26.0, *) {
                candidates.append(
                    "settings-navigation://com.apple.Settings.General/ManagedConfigurationList"
                )
            }
            candidates.append("App-Prefs:root=General&path=ManagedConfigurationList")
            candidates.append("prefs:root=General&path=ManagedConfigurationList")
        case .trust:
            if #available(iOS 26.0, *) {
                candidates.append(
                    "settings-navigation://com.apple.Settings.General/About/CERT_TRUST_SETTINGS"
                )
            }
            candidates.append(
                "App-Prefs:root=General&path=About/CertificateTrustSettings"
            )
            candidates.append(
                "prefs:root=General&path=About/CertificateTrustSettings"
            )
        }
        candidates.append(UIApplication.openSettingsURLString)
        pendingSettingsReturn = destination
        settingsBackgrounded = false
        tryOpen(
            candidates.compactMap { URL(string: $0) },
            index: 0
        ) { [weak self] opened in
            if !opened {
                self?.pendingSettingsReturn = nil
                self?.settingsBackgrounded = false
            }
            result(opened)
        }
    }

    private func tryOpen(
        _ urls: [URL],
        index: Int,
        result: @escaping (Bool) -> Void
    ) {
        guard index < urls.count else {
            result(false)
            return
        }
        UIApplication.shared.open(urls[index], options: [:]) { [weak self] opened in
            if opened {
                result(true)
            } else {
                self?.tryOpen(urls, index: index + 1, result: result)
            }
        }
    }

    private static func verify(root: Data, leaf: Data, host: String) -> Bool {
        guard SecCertificateCreateWithData(nil, root as CFData) != nil,
              let certificate = SecCertificateCreateWithData(nil, leaf as CFData),
              !host.isEmpty, host.utf8.count <= 253 else { return false }
        let policy = SecPolicyCreateSSL(true, host as CFString)
        var trust: SecTrust?
        // Only the leaf is supplied, so the system trust store must hold and trust the root.
        guard SecTrustCreateWithCertificates(certificate, policy, &trust) == errSecSuccess,
              let trust else { return false }
        SecTrustSetNetworkFetchAllowed(trust, false)
        guard SecTrustEvaluateWithError(trust, nil),
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let anchor = chain.last else { return false }
        return SecCertificateCopyData(anchor) as Data == root
    }

    private func export(_ arguments: Any?, result: @escaping FlutterResult) {
        guard pendingExport == nil, let bytes = arguments as? FlutterStandardTypedData,
              let certificate = SecCertificateCreateWithData(nil, bytes.data as CFData),
              var presenter = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive })?.windows
                .first(where: { $0.isKeyWindow })?.rootViewController else {
            result(FlutterError(code: "certificate_export", message: "Cannot open file picker", details: nil))
            return
        }
        while let presented = presenter.presentedViewController { presenter = presented }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let appName = (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? "ToWorld"
        let url = directory.appendingPathComponent("\(appName) CA.cer")
        pendingExport = result
        exportDirectory = directory
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try (SecCertificateCopyData(certificate) as Data).write(to: url, options: .atomic)
            let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
            picker.delegate = self
            presenter.present(picker, animated: true)
        } catch {
            finishExport(FlutterError(code: "certificate_export", message: error.localizedDescription, details: nil))
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        finishExport(!urls.isEmpty)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        finishExport(false)
    }

    private func finishExport(_ value: Any) {
        if let exportDirectory { try? FileManager.default.removeItem(at: exportDirectory) }
        exportDirectory = nil
        let reply = pendingExport
        pendingExport = nil
        reply?(value)
    }
}
