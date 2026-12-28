import 'dart:async';
import 'dart:typed_data';

import 'package:universal_ble/universal_ble.dart';

import '../sync/logger_session.dart';
import 'logger_link.dart';
import 'protocol.dart';

/// The phone's Bluetooth, for [LoggerLink].
class BleRadio implements LoggerRadio {
  const BleRadio();

  /// Android quietly downgrades a scan that has run for 30 minutes, so start a new one before that.
  static const _renewScan = Duration(minutes: 20);

  /// The logger advertises once a second to save its battery. Listen closely at
  /// first, so opening the app finds it at once, then ease off for the phone's battery.
  static const _closely = Duration(seconds: 30);

  @override
  Future<bool> ready() async {
    try {
      return await UniversalBle.hasPermissions() &&
          await UniversalBle.getBluetoothAvailabilityState() == AvailabilityState.poweredOn;
    } catch (_) {
      return false;
    }
  }

  @override
  Stream<void> get changes => UniversalBle.availabilityStream;

  @override
  Stream<FoundLogger> adverts() {
    StreamSubscription<BleDevice>? sub;
    Timer? renew, ease;
    Future<void> scan(AndroidScanMode mode) => UniversalBle.startScan(
          scanFilter: ScanFilter(withServices: [serviceUuid]),
          platformConfig: PlatformConfig(android: AndroidOptions(scanMode: mode)),
        );
    Future<void> stop() async {
      try {
        await UniversalBle.stopScan();
      } catch (_) {}
    }

    late final StreamController<FoundLogger> out;
    out = StreamController<FoundLogger>(
      onListen: () async {
        sub = UniversalBle.scanStream.listen((d) {
          final advertisesService = d.services.any((s) => s.toLowerCase() == serviceUuid);
          if (!advertisesService && d.name != advertisedName) return;
          if (!out.isClosed) out.add((id: d.deviceId, name: d.name ?? advertisedName, rssi: d.rssi ?? -999));
        });
        Future<void> again() async {
          await stop();
          if (out.isClosed || !out.hasListener) return;
          try {
            await scan(AndroidScanMode.balanced);
          } catch (e) {
            if (!out.isClosed) out.addError(e);
          }
        }

        ease = Timer(_closely, again);
        renew = Timer.periodic(_renewScan, (_) => again());
        try {
          await scan(AndroidScanMode.lowLatency);
          // Cancelled while the scan was starting.
          if (!out.hasListener) await stop();
        } catch (e) {
          if (!out.isClosed && out.hasListener) out.addError(e);
        }
      },
      onCancel: () async {
        ease?.cancel();
        renew?.cancel();
        await sub?.cancel();
        await stop();
      },
    );
    return out.stream;
  }

  @override
  Future<LoggerTransport> connect(String id) => BleLoggerTransport.connect(id);

  @override
  Future<void> close(LoggerTransport transport) => (transport as BleLoggerTransport).close();
}

/// The logger's GATT service over Bluetooth LE.
class BleLoggerTransport implements LoggerTransport {
  BleLoggerTransport._(this.deviceId);

  final String deviceId;
  final _disconnected = Completer<void>();
  StreamSubscription<bool>? _connSub;
  int mtu = 23;

  static Future<BleLoggerTransport> connect(String deviceId) async {
    final t = BleLoggerTransport._(deviceId);
    await UniversalBle.connect(deviceId, timeout: const Duration(seconds: 15));
    t._connSub = UniversalBle.connectionStream(deviceId).listen((up) {
      if (!up && !t._disconnected.isCompleted) t._disconnected.complete();
    });
    try {
      await UniversalBle.discoverServices(deviceId);
      // The logger asks for 247 itself; asking too covers phones that wait for
      // the central. Chunks are MTU - 8 bytes, so this makes transfers ~15x faster.
      try {
        t.mtu = await UniversalBle.requestMtu(deviceId, 247);
      } catch (_) {}
      try {
        await UniversalBle.requestConnectionPriority(deviceId, BleConnectionPriority.highPerformance);
      } catch (_) {}
      await UniversalBle.subscribeNotifications(deviceId, serviceUuid, txCharUuid);
    } catch (e) {
      await t.close();
      rethrow;
    }
    return t;
  }

  @override
  Stream<Uint8List> get notifications => UniversalBle.characteristicValueStream(deviceId, txCharUuid);

  @override
  Future<void> get disconnected => _disconnected.future;

  @override
  Future<void> write(Uint8List data) =>
      UniversalBle.write(deviceId, serviceUuid, rxCharUuid, data, withoutResponse: false);

  @override
  Future<void> writeFast(Uint8List data) =>
      UniversalBle.write(deviceId, serviceUuid, rxCharUuid, data, withoutResponse: true);

  Future<void> close() async {
    await _connSub?.cancel();
    try {
      await UniversalBle.disconnect(deviceId);
    } catch (_) {}
    if (!_disconnected.isCompleted) _disconnected.complete();
  }
}
