import 'dart:async';
import 'dart:io';

import 'package:atv_remote/atv/atv_controller.dart';
import 'package:atv_remote/atv/backend.dart';
import 'package:atv_remote/atv/certificate.dart';
import 'package:atv_remote/atv/discovery.dart';
import 'package:atv_remote/atv/paired_tv.dart';
import 'package:atv_remote/atv/remote_client.dart';
import 'package:atv_remote/atv/secret_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _InMemorySecretStore extends SecretStore {
  final Map<String, TvSecrets> _tvs = {};
  final Map<String, String> _raw = {};

  @override
  Future<TvSecrets> read(String id) async => _tvs[id] ?? const TvSecrets();

  @override
  Future<void> write(String id, TvSecrets secrets) async {
    if (secrets.isEmpty) {
      _tvs.remove(id);
    } else {
      _tvs[id] = secrets;
    }
  }

  @override
  Future<void> delete(String id) async {
    _tvs.remove(id);
  }

  @override
  Future<String?> readRaw(String key) async => _raw[key];

  @override
  Future<void> writeRaw(String key, String value) async {
    if (value.isEmpty) {
      _raw.remove(key);
    } else {
      _raw[key] = value;
    }
  }

  @override
  Future<void> deleteRaw(String key) async {
    _raw.remove(key);
  }
}

class _FakeBackend implements RemoteBackend {
  final Future<void> Function()? onConnect;
  final _ctrl = StreamController<RemoteConnectionState>.broadcast();
  RemoteConnectionState _state = RemoteConnectionState.disconnected;

  _FakeBackend({this.onConnect});

  @override
  RemoteProtocol get protocol => RemoteProtocol.googleTv;

  @override
  Stream<RemoteConnectionState> get stateStream => _ctrl.stream;

  @override
  RemoteConnectionState get state => _state;

  @override
  bool get isConnected => _state == RemoteConnectionState.connected;

  @override
  Future<void> connect() async {
    _state = RemoteConnectionState.connecting;
    _ctrl.add(_state);
    if (onConnect != null) {
      try {
        await onConnect!();
      } catch (e) {
        _state = RemoteConnectionState.disconnected;
        _ctrl.add(_state);
        rethrow;
      }
    }
    _state = RemoteConnectionState.connected;
    _ctrl.add(_state);
  }

  @override
  void sendKey(int keyCode) {}

  @override
  void launchApp(String uri) {}

  @override
  void sendText(String text) {}

  @override
  void backspace() {}

  @override
  void enter() {}

  @override
  void moveCursor(double dx, double dy) {}

  @override
  void click() {}

  @override
  Future<bool> startVoice() async => false;

  @override
  void sendVoiceChunk(List<int> pcm) {}

  @override
  void endVoice() {}

  @override
  void disconnect() {
    _state = RemoteConnectionState.disconnected;
    if (!_ctrl.isClosed) _ctrl.add(_state);
  }

  @override
  void dispose() {
    if (!_ctrl.isClosed) _ctrl.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    const recordChannel = MethodChannel('com.llfbandit.record/messages');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(recordChannel, (call) async => null);
  });

  test('load rehydrates saved TV credentials across app restarts', () async {
    final secrets = _InMemorySecretStore();
    const tv = PairedTv(
      host: '192.168.1.50',
      name: 'Acer TV',
      lastUsed: 1000,
      protocol: RemoteProtocol.googleTv,
      deviceId: 'mdns:AcerTV._androidtvremote2._tcp.local',
      certPem: 'CERT_PEM',
      keyPem: 'KEY_PEM',
    );
    SharedPreferences.setMockInitialValues({
      'atv_paired_tvs': PairedTv.encodeList([tv]),
      'atv_onboarded': true,
    });
    await secrets.write(tv.id, tv.secrets);

    final c = AtvController(
      secrets: secrets,
      backendFactory: (_) => _FakeBackend(),
    );
    await c.load();

    expect(c.stage, AppStage.remote);
    expect(c.activeTv?.hasCertificate, isTrue);
    expect(c.activeTv?.certPem, 'CERT_PEM');
    expect(c.activeTv?.keyPem, 'KEY_PEM');

    await c.connect();
    expect(c.isConnected, isTrue);
    expect(c.authRejected, isFalse);
    expect(c.stage, AppStage.remote);
    c.dispose();
  });

  test('load migrates legacy host-keyed secrets to stable deviceId key',
      () async {
    final secrets = _InMemorySecretStore();
    const tv = PairedTv(
      host: '192.168.1.50',
      name: 'Acer TV',
      lastUsed: 1000,
      protocol: RemoteProtocol.googleTv,
      deviceId: 'mdns:AcerTV._androidtvremote2._tcp.local',
    );
    SharedPreferences.setMockInitialValues({
      'atv_paired_tvs': PairedTv.encodeList([tv]),
    });
    final legacyKey = SecretStore.idFor(RemoteProtocol.googleTv.name, tv.host);
    await secrets.write(
      legacyKey,
      const TvSecrets(certPem: 'LEGACY_CERT', keyPem: 'LEGACY_KEY'),
    );

    final c = AtvController(secrets: secrets);
    await c.load();

    expect(c.activeTv?.certPem, 'LEGACY_CERT');
    expect(c.activeTv?.keyPem, 'LEGACY_KEY');
    final migrated = await secrets.read(tv.id);
    expect(migrated.certPem, 'LEGACY_CERT');
    c.dispose();
  });

  test('transient timeout/network failure never pops pairing or wipes secrets',
      () async {
    final secrets = _InMemorySecretStore();
    const tv = PairedTv(
      host: '192.168.1.50',
      name: 'Acer TV',
      lastUsed: 1000,
      protocol: RemoteProtocol.googleTv,
      deviceId: 'mdns:AcerTV',
      certPem: 'CERT_PEM',
      keyPem: 'KEY_PEM',
    );
    SharedPreferences.setMockInitialValues({
      'atv_paired_tvs': PairedTv.encodeList([tv]),
      'atv_onboarded': true,
    });
    await secrets.write(tv.id, tv.secrets);

    final c = AtvController(
      secrets: secrets,
      discoverFn: () async => const [],
      backendFactory: (_) => _FakeBackend(
        onConnect: () async => throw const RemoteConnectionTimeoutException(),
      ),
    );
    await c.load();
    await c.connect();

    expect(c.stage, AppStage.remote);
    expect(c.authRejected, isFalse);
    expect(c.isConnected, isFalse);
    expect((await secrets.read(tv.id)).certPem, 'CERT_PEM');
    c.dispose();
  });

  test('IP change resolves via discovery by deviceId and reconnects cleanly',
      () async {
    final secrets = _InMemorySecretStore();
    const tv = PairedTv(
      host: '192.168.1.50',
      name: 'Acer TV',
      lastUsed: 1000,
      protocol: RemoteProtocol.googleTv,
      deviceId: 'mdns:AcerTV',
      certPem: 'CERT_PEM',
      keyPem: 'KEY_PEM',
    );
    SharedPreferences.setMockInitialValues({
      'atv_paired_tvs': PairedTv.encodeList([tv]),
      'atv_onboarded': true,
    });
    await secrets.write(tv.id, tv.secrets);

    final attemptedHosts = <String>[];
    final c = AtvController(
      secrets: secrets,
      discoverFn: () async => [
        DiscoveredTv(
          name: 'Acer TV',
          host: '192.168.1.99',
          port: 6466,
          protocol: RemoteProtocol.googleTv,
          deviceId: 'mdns:AcerTV',
        ),
      ],
      backendFactory: (target) => _FakeBackend(
        onConnect: () async {
          attemptedHosts.add(target.host);
          if (target.host == '192.168.1.50') {
            throw const SocketException('Host unreachable');
          }
        },
      ),
    );
    await c.load();
    await c.connect();

    expect(attemptedHosts, ['192.168.1.50', '192.168.1.99']);
    expect(c.isConnected, isTrue);
    expect(c.activeTv?.host, '192.168.1.99');
    expect(c.pairedTvs, hasLength(1));
    expect(c.stage, AppStage.remote);
    c.dispose();
  });

  test('repeated auth rejection sets authRejected without auto-erasing creds',
      () async {
    final secrets = _InMemorySecretStore();
    const tv = PairedTv(
      host: '192.168.1.50',
      name: 'Acer TV',
      lastUsed: 1000,
      protocol: RemoteProtocol.googleTv,
      deviceId: 'mdns:AcerTV',
      certPem: 'CERT_PEM',
      keyPem: 'KEY_PEM',
    );
    SharedPreferences.setMockInitialValues({
      'atv_paired_tvs': PairedTv.encodeList([tv]),
      'atv_onboarded': true,
    });
    await secrets.write(tv.id, tv.secrets);

    var attempts = 0;
    final c = AtvController(
      secrets: secrets,
      backendFactory: (_) => _FakeBackend(
        onConnect: () async {
          attempts++;
          throw const RemoteNotPairedException();
        },
      ),
    );
    await c.load();
    await c.connect();

    expect(attempts, 2);
    expect(c.authRejected, isTrue);
    expect(c.stage, AppStage.remote);
    expect((await secrets.read(tv.id)).certPem, 'CERT_PEM');
    c.dispose();
  });

  test('two phones keep independent client IDs, certs, and forget isolation',
      () async {
    final storeA = _InMemorySecretStore();
    final storeB = _InMemorySecretStore();

    final idA = await storeA.getOrCreateClientId();
    final idB = await storeB.getOrCreateClientId();
    expect(idA, isNotEmpty);
    expect(idB, isNotEmpty);
    expect(idA, isNot(equals(idB)));
    expect(await storeA.getOrCreateClientId(), idA);

    final certA = ClientCertificate.generate(clientId: idA);
    final certB = ClientCertificate.generate(clientId: idB);
    expect(certA.certificatePem, isNot(equals(certB.certificatePem)));
    expect(certA.privateKeyPem, isNot(equals(certB.privateKeyPem)));

    const tvId = 'googleTv_mdns:AcerTV';
    await storeA.write(
      tvId,
      TvSecrets(certPem: certA.certificatePem, keyPem: certA.privateKeyPem),
    );
    await storeB.write(
      tvId,
      TvSecrets(certPem: certB.certificatePem, keyPem: certB.privateKeyPem),
    );

    await storeA.delete(tvId);
    expect((await storeA.read(tvId)).isEmpty, isTrue);
    expect((await storeB.read(tvId)).certPem, certB.certificatePem);
  });
}
