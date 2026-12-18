import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/account_issue.dart';
import '../core/allowed_apps.dart';
import '../core/hub_profile.dart';
import '../core/org_settings.dart';
import '../core/token.dart';
import 'clerk_api.g.dart';
import 'gate.dart';
import 'workspace_config.dart';

final _publishableKeyShape = RegExp(r'^pk_(test|live)_\S+$');

/// Entry point: call [init] at the top of `main`, after
/// `WidgetsFlutterBinding.ensureInitialized()`.
class KinWorkspace {
  const KinWorkspace._();

  /// Validates the key, configures the native Clerk SDK and returns a controller
  /// that already holds the restored session, if any.
  static Future<WorkspaceController> init(
    WorkspaceConfig config, {
    @visibleForTesting ClerkHostApi? host,
    @visibleForTesting List<String>? deviceLanguages,
  }) async {
    // Checked here because iOS stays silent about a bad key in release builds.
    if (!_publishableKeyShape.hasMatch(config.publishableKey)) {
      throw PlatformException(
        code: 'invalid_key',
        message: 'publishableKey must look like pk_test_... or pk_live_...',
      );
    }
    final api = host ?? ClerkHostApi();
    final controller = WorkspaceController._(
      config,
      api,
      deviceLanguages ??
          PlatformDispatcher.instance.locales
              .map((l) => l.toLanguageTag())
              .toList(),
    );
    ClerkEventsApi.setUp(controller);
    WorkspaceController._active = controller;
    try {
      await api.configure(config.publishableKey);
      controller.onState(await api.currentState());
      await controller._tail;
    } catch (_) {
      controller.dispose();
      rethrow;
    }
    return controller;
  }
}

/// Auth and Hub state for one app. The native SDK is the only source of truth:
/// every change arrives through [onState] and is applied one at a time.
class WorkspaceController implements ClerkEventsApi {
  WorkspaceController._(this._config, this._host, this._deviceLanguages)
    : _appOptions = CurrentAppOptions(
        currentOrigin: _config.appOrigin,
        originAliases: _config.originAliases,
      ) {
    _profile = _buildProfile();
    _lastLocale = _profile.locale;
    _startStuckTimer();
  }

  /// The controller that receives native events; the channel has one handler.
  static WorkspaceController? _active;

  final WorkspaceConfig _config;
  final ClerkHostApi _host;
  final List<String> _deviceLanguages;
  final CurrentAppOptions _appOptions;

  final _gateController = StreamController<WorkspaceGateState>.broadcast();
  final _localeController = StreamController<HubLocale>.broadcast();
  final _changesController = StreamController<void>.broadcast();
  final _issuesController = StreamController<AccountIssue>.broadcast();

  /// Every state change runs here, in arrival order.
  Future<void> _tail = Future.value();

  AuthStatus _status = AuthStatus.loading;
  String? _userId;
  String? _email;
  String? _fullName;
  Object? _metadata;
  List<WorkspaceAllowedApp> _allowedApps = const [];
  bool _isFresh = false;
  bool _isStuck = false;
  bool _clearing = false;
  int _freshGeneration = 0;

  /// The user whose data `signOut` already cleared, so the `signedOut` snapshot
  /// that follows does not clear a second time. Single use: see [_apply].
  String? _clearedFor;

  Timer? _stuckTimer;
  Future<String?>? _forcedRefresh;
  bool _presenting = false;
  bool _disposed = false;
  WorkspaceGateState _lastGate = WorkspaceGateState.loading;
  late HubLocale _lastLocale;

  /// Profile resolved for display; rebuilt on every snapshot.
  late HubProfileView _profile;
  HubProfileView get profile => _profile;

  AuthStatus get status => _status;
  String? get userId => _userId;
  bool get isFresh => _isFresh;

  /// True when `loading` has lasted longer than [WorkspaceConfig.stuckAfter].
  bool get isStuck => _isStuck;
  String? get hubUrl => _config.hubUrl;
  HubLocale get locale => _profile.locale;

  List<WorkspaceAllowedApp> get allowedApps =>
      _status == AuthStatus.signedIn ? _allowedApps : const [];

  List<AppSwitcherItem> get appSwitcher =>
      appSwitcherItems(allowedApps, _appOptions);

  WorkspaceGateState get gateState => computeGate(
    status: _status,
    clearing: _clearing,
    isFresh: _isFresh,
    hasAccess: hasAccessToCurrentApp(allowedApps, _appOptions),
  );

  /// The gate, emitted only when it changes.
  Stream<WorkspaceGateState> get gate => _gateController.stream;

  /// The language, emitted only when it changes.
  Stream<HubLocale> get localeChanges => _localeController.stream;

  /// Fires after every state change, including [isStuck].
  Stream<void> get changes => _changesController.stream;

  Stream<AccountIssue> get accountIssues => _issuesController.stream;

  TokenGetter get tokenGetter => getToken;

  void reportAccountIssue(AccountIssue issue) {
    if (!_disposed) _issuesController.add(issue);
  }

  @override
  void onState(AuthSnapshot snapshot) => _enqueue(() => _apply(snapshot));

  Future<void> _enqueue(Future<void> Function() job) =>
      _tail = _tail.then((_) async {
        try {
          await job();
        } catch (e) {
          // One failed job must not block the jobs behind it.
          _log('state update failed: $e');
        }
      });

  Future<void> _apply(AuthSnapshot snapshot) async {
    final previous = _userId;
    final next = snapshot.userId;
    final userChanged = next != previous;

    final mustClear =
        previous != null && userChanged && previous != _clearedFor;
    if (mustClear) await _clearLocalState();
    if (next != _clearedFor || (next != null && userChanged)) {
      _clearedFor = null;
    }

    if (mustClear) _clearing = false;
    _updateStuckTimer(snapshot.status);
    _status = snapshot.status;
    _userId = next;
    _email = snapshot.primaryEmail;
    _fullName = snapshot.fullName;
    _metadata = _decodeMetadata(snapshot.publicMetadataJson);
    _allowedApps = parseAllowedApps(_metadata);
    _profile = _buildProfile();

    if (next != null && userChanged) {
      _isFresh = false;
      _reloadUserThenMarkFresh(next);
    }
    _notify();
  }

  /// Clears the previous user's data. The gate shows `loading` from here until
  /// the caller resets `_clearing`, after it has applied what follows the clear.
  Future<void> _clearLocalState() async {
    _clearing = true;
    _notify();
    try {
      await _config.clearLocalState?.call();
    } catch (e) {
      _log('clearLocalState failed: $e');
    }
  }

  /// Not awaited by the queue: a hanging reload must not block later snapshots.
  void _reloadUserThenMarkFresh(String userId) {
    final generation = ++_freshGeneration;
    Future.any([
      _host.reloadUser().catchError(
        (Object e) => _log('reloadUser failed: $e'),
      ),
      Future<void>.delayed(_config.freshTimeout),
    ]).then(
      (_) => _enqueue(() async {
        // A later sign-in, even by the same user, owns the fresh mark now.
        if (_userId != userId || generation != _freshGeneration) return;
        _isFresh = true;
        _notify();
      }),
    );
  }

  Object? _decodeMetadata(String? json) {
    if (json == null) return null;
    try {
      final decoded = jsonDecode(json);
      return decoded is Map ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  HubProfileView _buildProfile() {
    final hubProfile = withOrgDefaults(
      parseHubProfile(_metadata),
      parseOrgSettings(_metadata),
    );
    return HubProfileView(
      profile: hubProfile,
      name: preferredName(hubProfile, _fullName, _email),
      locale: resolveHubLocale(hubProfile.language, _deviceLanguages),
      timeZone: hubProfile.timeZone,
    );
  }

  void _startStuckTimer() {
    _stuckTimer?.cancel();
    _stuckTimer = Timer(_config.stuckAfter, () {
      _isStuck = true;
      _notify();
    });
  }

  void _updateStuckTimer(AuthStatus next) {
    if (next == AuthStatus.loading) {
      if (_status != AuthStatus.loading) _startStuckTimer();
      return;
    }
    _stuckTimer?.cancel();
    _isStuck = false;
  }

  void _notify() {
    if (_disposed) return;
    final gateNow = gateState;
    if (gateNow != _lastGate) {
      _lastGate = gateNow;
      _gateController.add(gateNow);
    }
    if (locale != _lastLocale) {
      _lastLocale = locale;
      _localeController.add(locale);
    }
    _changesController.add(null);
  }

  /// A token for [WorkspaceConfig.jwtTemplate], or null when none can be minted.
  /// Never throws and never changes [status]: a null token while signed in is a
  /// temporary failure, not the end of the session.
  Future<String?> getToken({bool forceRefresh = false}) {
    if (!forceRefresh) return _fetchToken(skipCache: false);
    return _forcedRefresh ??= _fetchToken(
      skipCache: true,
    ).whenComplete(() => _forcedRefresh = null);
  }

  Future<String?> _fetchToken({required bool skipCache}) async {
    try {
      return await _host.getToken(_config.jwtTemplate, skipCache);
    } catch (_) {
      return null; // The error text could carry token details.
    }
  }

  /// Opens the native sign-in. True once signed in; false when dismissed.
  Future<bool> presentAuth() async {
    if (_status == AuthStatus.signedIn) return true;
    if (_presenting) throw PlatformException(code: 'already_presenting');
    _presenting = true;
    try {
      final signedIn = await _host.presentAuth();
      await _tail;
      return signedIn;
    } finally {
      _presenting = false;
    }
  }

  Future<void> reloadUser() async {
    await _host.reloadUser();
    await _tail;
  }

  Future<void> retry() async {
    await _host.retry();
    await _tail;
  }

  /// Clears local data while the token still works, then signs out natively.
  /// A network failure on the native call is only logged: both SDKs sign out
  /// on the device anyway.
  Future<void> signOut() async {
    await _enqueue(() async {
      final id = _userId;
      if (id == null || id == _clearedFor) return;
      _clearedFor = id;
      await _clearLocalState();
    });
    try {
      await _host.signOut();
    } catch (e) {
      _log('host.signOut failed: $e');
    }
    // Normally the `signedOut` snapshot is already applied; this only matters when
    // the native call failed without changing state.
    await _enqueue(() async {
      _clearing = false;
      // Native sign-out failed: the user stays, so the marker must not suppress
      // the clear when they are revoked later.
      if (_userId == _clearedFor) _clearedFor = null;
      _notify();
    });
  }

  void dispose() {
    _disposed = true;
    _stuckTimer?.cancel();
    if (identical(_active, this)) {
      ClerkEventsApi.setUp(null);
      _active = null;
    }
    _gateController.close();
    _localeController.close();
    _changesController.close();
    _issuesController.close();
  }

  void _log(String message) => debugPrint('kin_workspace: $message');
}
