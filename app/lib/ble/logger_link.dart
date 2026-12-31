import 'dart:async';

import 'package:flutter/foundation.dart';

import '../sync/logger_session.dart';
import 'protocol.dart';

/// A logger seen while looking: its address, name and signal strength.
typedef FoundLogger = ({String id, String name, int rssi});

/// The phone's Bluetooth, as [LoggerLink] uses it. The real one is
/// `BleRadio` (ble_link.dart); tests use a fake.
abstract class LoggerRadio {
  /// Bluetooth is on and the app may use it. Never asks for anything.
  Future<bool> ready();

  /// Bluetooth went on or off.
  Stream<void> get changes;

  /// Every advert from a logger, for as long as someone listens.
  Stream<FoundLogger> adverts();

  Future<LoggerTransport> connect(String id);
  Future<void> close(LoggerTransport transport);
}

enum LinkState {
  /// Not looking: the app isn't on screen, or Bluetooth is off or not allowed.
  off,

  /// Looking quietly. Connects to a logger as soon as it's seen.
  looking,
  connecting,
  connected,

  /// Let go of a logger that is still about. It connects by itself again after a
  /// while; [LoggerLink.run] connects straight away.
  resting,
}

/// No logger was seen in time.
class LoggerNotFound implements Exception {
  @override
  String toString() => 'No logger found';
}

/// The search was stopped with [LoggerLink.stopLooking].
class LookingStopped implements Exception {}

/// Connecting to a logger that was seen didn't work.
class ConnectFailed implements Exception {
  ConnectFailed(this.cause);
  final Object cause;
  @override
  String toString() => '$cause';
}

/// The app's one link to the logger, shared by syncing and firmware updates.
///
/// While the app is on screen it looks for a logger quietly, connects when it
/// sees one, calls [onConnected] (which syncs), and stays connected for
/// whatever comes next. One thing uses the link at a time: see [run].
///
/// It lets go once it has been idle for [idleAfter], or when the app leaves the
/// screen: a connection costs the logger battery and keeps other phones out. It
/// looks in again every [lookInEvery], and each time the app comes back.
///
/// Older firmware has to be put in Transfer mode, records nothing there, and
/// stays in it for as long as a phone is connected and 10 minutes after. So the
/// link doesn't connect to that by itself again until it has been out of it.
class LoggerLink extends ChangeNotifier {
  LoggerLink(this.radio);

  final LoggerRadio radio;

  @visibleForTesting
  DateTime Function() now = DateTime.now;

  /// Runs after each connection the link makes by itself.
  Future<void> Function()? onConnected;

  /// Connected with nothing to do for this long: let go.
  static const idleAfter = Duration(minutes: 2);

  /// No advert for this long while looking: the logger is out of reach (or left Transfer mode).
  Duration get goneAfter => Duration(seconds: records == true ? 60 : 20);

  /// How often to sync with a logger that stays near while the app is open.
  static const lookInEvery = Duration(minutes: 10);

  /// Older firmware leaves Transfer mode by itself 10 minutes after the phone
  /// goes, so an advert later than this is a new visit.
  static const transferVisit = Duration(minutes: 10, seconds: 15);

  Duration get restFor => records == true ? lookInEvery : transferVisit;

  /// New firmware tests itself for a minute after an update, so look in after that.
  static const restartTime = Duration(seconds: 70);

  /// The logger goes on recording while a phone is connected (protocol v6), so
  /// it can always be found. Null until this phone has met one.
  bool? get records => _records;
  bool? _records;
  set records(bool? v) {
    if (_records == v || _disposed) return;
    _records = v;
    notifyListeners();
  }

  /// Waits before connecting by itself again after something went wrong.
  static const retryAfter = [Duration(seconds: 3), Duration(seconds: 15)];

  LinkState _state = LinkState.off;
  LinkState get state => _state;

  /// The logger's name, once one has been seen.
  String? name;

  LoggerTransport? _transport;
  LoggerSession? _session;
  bool get connected => _session != null;

  /// Something is using the link, or waiting to.
  bool get inUse => _users > 0;
  int _users = 0;
  Future<void> _last = Future.value();

  bool _onScreen = false;
  bool _starting = false;
  StreamSubscription<FoundLogger>? _scan;
  StreamSubscription<void>? _changes;
  final _found = <String, FoundLogger>{};
  Timer? _gather, _tick, _idle, _retry;
  Completer<LoggerSession>? _wanted;
  Duration _quiet = Duration.zero; // looking, with no advert since
  DateTime? _restedFrom;
  bool _inReach = false;
  bool _used = false; // something worked on this connection
  int _failures = 0;
  bool _disposed = false;

  /// A logger is near enough to use right now.
  bool get inReach => connected || _inReach;

  void _set(LinkState s) {
    if (_state == s || _disposed) return;
    debugPrint('[link] ${s.name}');
    _state = s;
    notifyListeners();
  }

  // ---- On and off the screen ----

  /// The app is on screen: look for the logger.
  void resume() {
    _onScreen = true;
    if (records == true) _restedFrom = null;
    _changes ??= radio.changes.listen((_) => unawaited(_look()));
    unawaited(_look());
  }

  /// The app left the screen: let the logger go as soon as nothing is using it.
  void pause() {
    _onScreen = false;
    _retry?.cancel();
    if (!inUse) unawaited(_letGo());
  }

  /// Starts looking if it should be and can. Call it after a permission changes.
  Future<void> _look() async {
    if (_starting || _disposed) return;
    _starting = true;
    try {
      final ready = await radio.ready();
      if (_disposed) return;
      if (!ready) {
        await _stopScan();
        if (!connected && _state != LinkState.connecting) _set(LinkState.off);
        return;
      }
      if (connected || _state == LinkState.connecting || _scan != null) return;
      if (!_onScreen && _wanted == null) return;
      if (_restedFrom case final t? when now().difference(t) >= restFor) _restedFrom = null;
      _set(_restedFrom != null ? LinkState.resting : LinkState.looking);
      _quiet = Duration.zero;
      _found.clear();
      _scan = radio.adverts().listen(_onAdvert, onError: (Object e) {
        debugPrint('[link] scan: $e');
        unawaited(_stopScan());
        if (_wanted?.isCompleted == false) _wanted!.completeError(ConnectFailed(e));
        _wanted = null;
        _set(LinkState.off);
        // Android refuses a scan now and then; it's fine a little later.
        _again(retryAfter.last);
      });
      _tick = Timer.periodic(const Duration(seconds: 5), (_) => _onTick());
    } finally {
      _starting = false;
    }
  }

  Future<void> _stopScan() async {
    _tick?.cancel();
    _gather?.cancel();
    _gather = null;
    final s = _scan;
    _scan = null;
    await s?.cancel();
  }

  void _onTick() {
    _quiet += const Duration(seconds: 5);
    if (_quiet >= goneAfter) {
      _setInReach(false);
      _failures = 0;
      if (_state == LinkState.resting) _rest(false);
    } else if (_state == LinkState.resting && now().difference(_restedFrom!) >= restFor) {
      _rest(false);
    }
  }

  void _rest(bool on) {
    _restedFrom = on ? now() : null;
    if (!on) _set(LinkState.looking);
  }

  void _setInReach(bool v) {
    if (_inReach == v) return;
    _inReach = v;
    if (!_disposed) notifyListeners();
  }

  void _onAdvert(FoundLogger d) {
    _quiet = Duration.zero;
    name = d.name;
    _found[d.id] = d;
    _setInReach(true);
    final wanted = _wanted != null;
    if (!wanted && (_state != LinkState.looking || _retry?.isActive == true)) return;
    // Give a second logger nearby a moment to show up, then take the closest.
    _gather ??= Timer(const Duration(milliseconds: 800), () {
      _gather = null;
      if (_found.isEmpty || connected || _state == LinkState.connecting) return;
      final best = _found.values.reduce((a, b) => b.rssi > a.rssi ? b : a);
      unawaited(_connect(best));
    });
  }

  Future<void> _connect(FoundLogger d) async {
    _set(LinkState.connecting);
    name = d.name;
    await _stopScan();
    final LoggerTransport t;
    try {
      t = await radio.connect(d.id);
    } catch (e) {
      debugPrint('[link] connect: $e');
      final w = _wanted;
      _wanted = null;
      _restedFrom = null;
      _set(LinkState.off);
      if (w != null && !w.isCompleted) w.completeError(ConnectFailed(e));
      _failed();
      return;
    }
    if (_disposed || (!_onScreen && _wanted == null)) {
      await radio.close(t);
      _set(LinkState.off);
      return;
    }
    final s = LoggerSession(t);
    _transport = t;
    _session = s;
    _used = false;
    _restedFrom = null;
    _inReach = true;
    unawaited(t.disconnected.then((_) => _dropped(t)));
    _set(LinkState.connected);
    final w = _wanted;
    _wanted = null;
    if (w != null) {
      if (!w.isCompleted) w.complete(s);
    } else {
      await onConnected?.call();
      if (!inUse && _transport == t) _settle();
    }
  }

  // ---- Using it ----

  /// Runs [op] on the link once nothing else is using it, connecting first if
  /// needed. Throws [LoggerNotFound], [ConnectFailed] or [LookingStopped] if
  /// there's no logger to run it on.
  Future<T> run<T>(Future<T> Function(LoggerSession session) op, {Duration timeout = const Duration(seconds: 20)}) async {
    final before = _last;
    final mine = Completer<void>();
    _last = mine.future;
    _users++;
    _idle?.cancel();
    try {
      await before;
      final s = _session ?? await _open(timeout);
      try {
        return await op(s);
      } finally {
        if (s.version > 0) records = s.version >= recordsWhileConnectedVersion;
      }
    } finally {
      _users--;
      mine.complete();
      if (!inUse) _settle();
    }
  }

  Future<LoggerSession> _open(Duration timeout) async {
    final w = _wanted = Completer<LoggerSession>();
    w.future.ignore();
    final limit = Timer(timeout, () {
      // Once one is seen, connecting has its own time limit.
      if (_state == LinkState.connecting || _gather != null || w.isCompleted) return;
      if (_wanted == w) _wanted = null;
      w.completeError(LoggerNotFound());
    });
    try {
      await _look();
      return await w.future;
    } finally {
      limit.cancel();
    }
  }

  /// Gives up a search that [run] is waiting on. The quiet one goes on.
  void stopLooking() {
    final w = _wanted;
    _wanted = null;
    if (w != null && !w.isCompleted) w.completeError(LookingStopped());
  }

  /// The last thing on this link worked, so there's no need to connect again by itself.
  void worked() {
    _used = true;
    _failures = 0;
  }

  /// Closes a link that misbehaved. It connects again by itself after a
  /// moment, unless [again] is false or it has failed too often.
  Future<void> drop({bool again = true}) async {
    if (!connected) return;
    if (!again) _rest(true);
    await _close();
    if (again) {
      _failed();
    } else {
      unawaited(_look());
    }
  }

  /// The logger is restarting into new firmware: let go, and look in once it has tested itself.
  Future<void> restarting() async {
    await _close();
    _failures = 0;
    _rest(false);
    _setInReach(false);
    _again(restartTime);
    unawaited(_look());
  }

  void _failed() {
    if (_failures < retryAfter.length) {
      _again(retryAfter[_failures++]);
    } else {
      _rest(true);
    }
    unawaited(_look());
  }

  void _again(Duration wait) {
    _retry?.cancel();
    _retry = Timer(wait, () => unawaited(_look()));
  }

  /// Nothing is using the link now.
  void _settle() {
    if (_disposed) return;
    if (!_onScreen) {
      unawaited(_letGo());
    } else if (connected) {
      _idle?.cancel();
      _idle = Timer(idleAfter, () => unawaited(_letGo()));
    }
  }

  Future<void> _letGo() async {
    if (connected) {
      debugPrint('[link] letting the logger go');
      _rest(true);
      await _close();
    }
    if (inUse) return;
    if (_onScreen) {
      await _look();
    } else {
      await _stopScan();
      _setInReach(false);
      _set(LinkState.off);
    }
  }

  Future<void> _close() async {
    _idle?.cancel();
    final s = _session, t = _transport;
    _session = null;
    _transport = null;
    s?.dispose();
    _set(LinkState.off);
    if (t != null) await radio.close(t);
  }

  /// The link went down by itself: out of reach, or the logger was switched off.
  void _dropped(LoggerTransport t) {
    if (_transport != t || _disposed) return;
    debugPrint('[link] the logger disconnected');
    _idle?.cancel();
    _session?.dispose();
    _session = null;
    _transport = null;
    _inReach = false;
    unawaited(radio.close(t));
    _set(LinkState.off);
    if (_used && !inUse) {
      _rest(true);
      unawaited(_look());
    } else {
      _failed();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    for (final t in [_gather, _tick, _idle, _retry]) {
      t?.cancel();
    }
    _scan?.cancel();
    _changes?.cancel();
    _session?.dispose();
    if (_transport case final t?) radio.close(t);
    super.dispose();
  }
}
