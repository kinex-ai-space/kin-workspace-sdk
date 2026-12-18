import ClerkKit
import ClerkKitUI
import Flutter
import OSLog
import SwiftUI
import UIKit

@MainActor
public final class KinWorkspacePlugin: NSObject, FlutterPlugin, ClerkHostApi {
  private static let log = Logger(subsystem: "com.kinex.kin_workspace", category: "KinWorkspace")

  private var events: ClerkEventsApi?
  // The instance Clerk.configure returns. Clerk.shared is never used.
  private var clerk: Clerk?
  private var lastObserved: AuthSnapshot?
  private var isObserving = false
  private var foregroundTask: Task<Void, Never>?
  private var pendingAuth: CheckedContinuation<Bool, Error>?
  private weak var authHost: UIViewController?

  // Only wires the channels. A background engine attaches this plugin too and must not touch Clerk.
  public static func register(with registrar: FlutterPluginRegistrar) {
    let plugin = KinWorkspacePlugin()
    plugin.events = ClerkEventsApi(binaryMessenger: registrar.messenger())
    ClerkHostApiSetup.setUp(binaryMessenger: registrar.messenger(), api: plugin)
    registrar.publish(plugin)
  }

  public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
    ClerkHostApiSetup.setUp(binaryMessenger: registrar.messenger(), api: nil)
    isObserving = false
    foregroundTask?.cancel()
    failPendingAuth()
    authHost?.dismiss(animated: false)
  }

  // MARK: - ClerkHostApi

  func configure(publishableKey: String) async throws {
    try await guarded {
      if let clerk {
        try Self.requireSameKey(publishableKey, as: clerk)
        return
      }
      // Returns an unconfigured instance (empty key) when the key is invalid.
      let configured = Clerk.configure(publishableKey: publishableKey)
      try Self.requireSameKey(publishableKey, as: configured)
      clerk = configured
      startObserving()
      retryWhenForegrounded()
    }
  }

  // Pigeon declares this requirement without actor isolation; it is always called on the main thread.
  nonisolated func currentState() throws -> AuthSnapshot {
    MainActor.assumeIsolated { currentSnapshot() }
  }

  func presentAuth() async throws -> Bool {
    try await guarded {
      guard let clerk else { throw PigeonError(code: "unknown", message: "configure was not called", details: nil) }
      if clerk.session?.status == .active { return true }
      if pendingAuth != nil { throw PigeonError(code: "already_presenting", message: "AuthView is already open", details: nil) }
      guard let presenter = topViewController() else {
        throw PigeonError(code: "no_activity", message: "No view controller to present from", details: nil)
      }
      return try await withCheckedThrowingContinuation { continuation in
        pendingAuth = continuation
        let authView = AuthView(mode: .signIn, isDismissible: true, onAuthComplete: { [weak self] in
          self?.finishAuth(completed: true)
          // AuthView may not dismiss itself inside a UIKit-presented host.
          if let host = self?.authHost, host.presentingViewController != nil, !host.isBeingDismissed {
            host.dismiss(animated: true)
          }
        })
        let host = AuthHostingController(rootView: authView.environment(clerk)) { [weak self] in
          self?.finishAuth(completed: false)
        }
        host.modalPresentationStyle = .pageSheet
        authHost = host
        presenter.present(host, animated: true)
      }
    }
  }

  func getToken(template: String?, skipCache: Bool) async throws -> String? {
    guard let clerk else { return nil }
    // Every failure is reported as "no token"; the Dart side decides what that means.
    return try? await clerk.auth.getToken(.init(template: template, skipCache: skipCache))
  }

  func reloadUser() async throws {
    guard let clerk else { return }
    await attempt("reloadUser") { _ = try await clerk.user?.reload() }
    await emitCurrentState()
  }

  func retry() async throws {
    guard let clerk else { return }
    await attempt("refreshEnvironment") { _ = try await clerk.refreshEnvironment() }
    await attempt("refreshClient") { _ = try await clerk.refreshClient() }
    await emitCurrentState()
  }

  func signOut() async throws {
    guard let clerk else { return }
    // Clerk signs out on the device even when the server call fails.
    await attempt("signOut") { try await clerk.auth.signOut() }
    await emitCurrentState()
  }

  // MARK: - Auth presentation

  // Completes presentAuth exactly once, whichever exit comes first. Dart sees the new state before the result.
  private func finishAuth(completed: Bool) {
    guard let continuation = pendingAuth else { return }
    pendingAuth = nil
    Task {
      await emitCurrentState()
      continuation.resume(returning: completed)
    }
  }

  private func failPendingAuth() {
    guard let continuation = pendingAuth else { return }
    pendingAuth = nil
    continuation.resume(throwing: PigeonError(code: "cancelled", message: "Auth was cancelled before it finished", details: nil))
  }

  private func topViewController() -> UIViewController? {
    let scene = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }
    var top = scene?.keyWindow?.rootViewController
    while let presented = top?.presentedViewController { top = presented }
    return top
  }

  // MARK: - State

  private func currentSnapshot() -> AuthSnapshot {
    let user = clerk?.user
    return snapshotOf(
      isLoaded: clerk?.isLoaded ?? false,
      status: clerk?.session?.status,
      userId: user?.id,
      email: user?.primaryEmailAddress?.emailAddress,
      firstName: user?.firstName,
      lastName: user?.lastName,
      metadataJson: user?.publicMetadata.flatMap(jsonString)
    )
  }

  private func jsonString(_ json: JSON) -> String? {
    guard let data = try? JSONEncoder().encode(json) else { return nil }
    return String(data: data, encoding: .utf8)
  }

  private func startObserving() {
    isObserving = true
    observe()
  }

  // withObservationTracking fires once, and onChange runs before the value changes.
  // So the snapshot is read in a later main-actor task, which also re-arms the tracking.
  private func observe() {
    guard isObserving, let clerk else { return }
    withObservationTracking {
      _ = (clerk.isLoaded, clerk.session, clerk.user)
    } onChange: { [weak self] in
      Task { @MainActor in
        guard let self else { return }
        self.observe()
        await self.emitIfChanged()
      }
    }
  }

  private func emitIfChanged() async {
    let snapshot = currentSnapshot()
    guard snapshot != lastObserved else { return }
    lastObserved = snapshot
    await emit(snapshot)
  }

  private func emitCurrentState() async {
    await emit(currentSnapshot())
  }

  // Dart may not be listening (hot restart, engine teardown). A failed emit must not
  // fail the command that triggered it; the next snapshot catches up.
  private func emit(_ snapshot: AuthSnapshot) async {
    do {
      try await events?.onState(snapshot: snapshot)
    } catch {
      Self.log.warning("Could not emit auth state: \(String(describing: type(of: error)), privacy: .public)")
    }
  }

  // iOS can stay in loading after an offline first launch, and the SDK does not retry the environment.
  private func retryWhenForegrounded() {
    foregroundTask = Task { [weak self] in
      for await _ in NotificationCenter.default.notifications(named: UIApplication.willEnterForegroundNotification) {
        guard let self, self.currentSnapshot().status == .loading else { continue }
        try? await self.retry()
      }
    }
  }

  // MARK: - Helpers

  private static func requireSameKey(_ key: String, as clerk: Clerk) throws {
    guard !clerk.publishableKey.isEmpty else {
      throw PigeonError(code: "invalid_key", message: "Clerk rejected the publishable key", details: nil)
    }
    guard clerk.publishableKey == key.trimmingCharacters(in: .whitespacesAndNewlines) else {
      throw PigeonError(code: "config_mismatch", message: "Clerk is already configured with a different key", details: nil)
    }
  }

  private func attempt(_ name: String, _ work: () async throws -> Void) async {
    do {
      try await work()
    } catch {
      Self.log.warning("\(name, privacy: .public) failed: \(String(describing: type(of: error)), privacy: .public)")
    }
  }

  private func guarded<T>(_ body: () async throws -> T) async throws -> T {
    do {
      return try await body()
    } catch {
      throw asPigeonError(error)
    }
  }
}

/// Reports every way the sheet can go away: swipe down, AuthView's close button, or AuthView
/// dismissing itself. None of the programmatic ones reach a presentation delegate.
private final class AuthHostingController: UIHostingController<AnyView> {
  private let onDismiss: () -> Void

  init(rootView: some View, onDismiss: @escaping () -> Void) {
    self.onDismiss = onDismiss
    super.init(rootView: AnyView(rootView))
  }

  @available(*, unavailable)
  required dynamic init?(coder aDecoder: NSCoder) { fatalError("init(coder:) is not supported") }

  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)
    if isBeingDismissed { onDismiss() }
  }
}
