import 'dart:typed_data';

import '../proto/protobuf.dart';

// ============================ Pairing (polo.proto) ============================
//
// OuterMessage {
//   required uint32 protocol_version = 1 [default = 1];
//   required Status status = 2;          // 200 = OK
//   optional PairingRequest pairing_request = 10;
//   optional PairingRequestAck pairing_request_ack = 11;
//   optional Options options = 20;
//   optional Configuration configuration = 30;
//   optional ConfigurationAck configuration_ack = 31;
//   optional Secret secret = 40;
//   optional SecretAck secret_ack = 41;
// }

class PairingStatus {
  static const int ok = 200;
  static const int error = 400;
  static const int badConfiguration = 401;
  static const int badSecret = 402;
}

class PairingMessages {
  /// OuterMessage + PairingRequest{ service_name=1, client_name=2 }
  static Uint8List pairingRequest({
    required String serviceName,
    required String clientName,
  }) {
    final req = ProtoWriter()
      ..writeString(1, serviceName)
      ..writeString(2, clientName);
    return _outer(10, req);
  }

  /// OuterMessage + Options:
  ///   Options {
  ///     repeated Encoding input_encodings = 1;
  ///     optional RoleType preferred_role = 3;   // 1 = INPUT
  ///   }
  ///   Encoding { type=1 (HEXADECIMAL=3), symbol_length=2 (6) }
  /// Matches the reference client, which sets only input_encodings and
  /// preferred_role (no output_encodings).
  static Uint8List optionsHex() {
    final encoding = ProtoWriter()
      ..writeEnum(1, 3) // ENCODING_TYPE_HEXADECIMAL
      ..writeUint(2, 6); // symbol_length
    final options = ProtoWriter()
      ..writeEnum(3, 1) // preferred_role = ROLE_TYPE_INPUT
      ..writeMessage(1, encoding); // input_encodings
    return _outer(20, options);
  }

  /// OuterMessage + Configuration:
  ///   Configuration { encoding=1 (Encoding), client_role=2 (RoleType) }
  static Uint8List configuration() {
    final encoding = ProtoWriter()
      ..writeEnum(1, 3) // HEXADECIMAL
      ..writeUint(2, 6);
    final config = ProtoWriter()
      ..writeMessage(1, encoding)
      ..writeEnum(2, 1); // client_role = INPUT
    return _outer(30, config);
  }

  /// OuterMessage + Secret{ secret=1 bytes }
  static Uint8List secret(Uint8List secretBytes) {
    final s = ProtoWriter()..writeBytes(1, secretBytes);
    return _outer(40, s);
  }

  static Uint8List _outer(int field, ProtoWriter payload) {
    final outer = ProtoWriter()
      ..writeUint(1, 2) // protocol_version (reference uses 2)
      ..writeEnum(2, PairingStatus.ok) // status
      ..writeMessage(field, payload);
    return outer.toBytes();
  }
}

/// Parsed view of an incoming pairing OuterMessage.
class PairingResponse {
  final int status;
  final bool hasRequestAck;
  final bool hasOptions;
  final bool hasConfigurationAck;
  final bool hasSecretAck;

  PairingResponse({
    required this.status,
    required this.hasRequestAck,
    required this.hasOptions,
    required this.hasConfigurationAck,
    required this.hasSecretAck,
  });

  bool get ok => status == PairingStatus.ok;

  static PairingResponse parse(Uint8List bytes) {
    final fields = ProtoReader(bytes).readAll();
    return PairingResponse(
      status: fields[2]?.varint ?? PairingStatus.error,
      hasRequestAck: fields.containsKey(11),
      hasOptions: fields.containsKey(20),
      hasConfigurationAck: fields.containsKey(31),
      hasSecretAck: fields.containsKey(41),
    );
  }
}

// ========================= Remote (remotemessage.proto) =======================
//
// RemoteMessage {
//   RemoteConfigure remote_configure = 1;
//   RemoteSetActive remote_set_active = 2;
//   RemoteError remote_error = 3;
//   RemotePingRequest remote_ping_request = 8;
//   RemotePingResponse remote_ping_response = 9;
//   RemoteKeyInject remote_key_inject = 10;
//   RemoteImeKeyInject remote_ime_key_inject = 20;
//   RemoteImeBatchEdit remote_ime_batch_edit = 21;
//   RemoteSetVolumeLevel remote_set_volume_level = 50;
//   RemoteAppLinkLaunchRequest remote_app_link_launch_request = 90;
// }

class RemoteMessages {
  /// The feature bitmask we advertise (matches the reference client):
  /// PING(2) | KEY(4) | VOICE(8) | POWER(32) | VOLUME(64) | APP_LINK(512) = 622.
  static const int activeFeatures = 2 | 4 | 8 | 32 | 64 | 512; // 622
  static const int featureIme = 16;

  /// remote_configure (1):
  ///   RemoteConfigure { code1=1, device_info=2 RemoteDeviceInfo }
  ///   RemoteDeviceInfo { model=1, vendor=2, unknown1=3, unknown2=4,
  ///                      package_name=5, app_version=6 }
  ///
  /// Important: the reply must set code1 to the feature bitmask and fill ONLY
  /// unknown1/unknown2/package_name/app_version (no model/vendor) — exactly
  /// like the reference client, or the TV rejects it with remote_error and
  /// closes the socket.
  static Uint8List configure({int features = activeFeatures}) {
    final deviceInfo = ProtoWriter()
      ..writeInt(3, 1) // unknown1
      ..writeString(4, '1') // unknown2
      ..writeString(5, 'atvremote') // package_name
      ..writeString(6, '1.0.0'); // app_version
    final configure = ProtoWriter()
      ..writeInt(1, features)
      ..writeMessage(2, deviceInfo);
    final msg = ProtoWriter()..writeMessage(1, configure);
    return msg.toBytes();
  }

  /// remote_set_active (2): RemoteSetActive { active=1 }
  static Uint8List setActive(int active) {
    final sa = ProtoWriter()..writeInt(1, active);
    final msg = ProtoWriter()..writeMessage(2, sa);
    return msg.toBytes();
  }

  /// remote_ping_response (9): RemotePingResponse { val1=1 }
  static Uint8List pingResponse(int val1) {
    final pr = ProtoWriter()..writeInt(1, val1);
    final msg = ProtoWriter()..writeMessage(9, pr);
    return msg.toBytes();
  }

  /// remote_key_inject (10):
  ///   RemoteKeyInject { key_code=1 (RemoteKeyCode), direction=2 (RemoteDirection) }
  static Uint8List keyInject({required int keyCode, required int direction}) {
    final ki = ProtoWriter()
      ..writeEnum(1, keyCode)
      ..writeEnum(2, direction);
    final msg = ProtoWriter()..writeMessage(10, ki);
    return msg.toBytes();
  }

  /// remote_app_link_launch_request (90):
  ///   RemoteAppLinkLaunchRequest { app_link=1 }
  static Uint8List appLink(String uri) {
    final al = ProtoWriter()..writeString(1, uri);
    final msg = ProtoWriter()..writeMessage(90, al);
    return msg.toBytes();
  }

  /// remote_ime_batch_edit (21):
  ///   RemoteImeBatchEdit { ime_counter=1, field_counter=2, edit_info=3 }
  ///   RemoteEditInfo { insert=1, text_field_status=2 RemoteImeObject }
  ///   RemoteImeObject { start=1, end=2, value=3 }
  static Uint8List imeBatchEdit({
    required int imeCounter,
    required int fieldCounter,
    required int start,
    required int end,
    required String text,
    int insertType = 1,
  }) {
    final imeObject = ProtoWriter()
      ..writeInt(1, start)
      ..writeInt(2, end)
      ..writeString(3, text);
    final editInfo = ProtoWriter()
      ..writeInt(1, insertType)
      ..writeMessage(2, imeObject);
    final batch = ProtoWriter()
      ..writeInt(1, imeCounter)
      ..writeInt(2, fieldCounter)
      ..writeMessage(3, editInfo);
    final msg = ProtoWriter()..writeMessage(21, batch);
    return msg.toBytes();
  }

  /// remote_voice_begin (30): RemoteVoiceBegin { session_id=1 }
  static Uint8List voiceBegin(int sessionId) {
    final vb = ProtoWriter()..writeInt(1, sessionId);
    final msg = ProtoWriter()..writeMessage(30, vb);
    return msg.toBytes();
  }

  /// remote_voice_payload (31): RemoteVoicePayload { session_id=1, samples=2 }
  static Uint8List voicePayload(int sessionId, List<int> samples) {
    final vp = ProtoWriter()
      ..writeInt(1, sessionId)
      ..writeBytes(2, samples);
    final msg = ProtoWriter()..writeMessage(31, vp);
    return msg.toBytes();
  }

  /// remote_voice_end (32): RemoteVoiceEnd { session_id=1 }
  static Uint8List voiceEnd(int sessionId) {
    final ve = ProtoWriter()..writeInt(1, sessionId);
    final msg = ProtoWriter()..writeMessage(32, ve);
    return msg.toBytes();
  }
}

/// Voice session event initiated or ended by the Android TV (field 30 / 32).
sealed class RemoteVoiceEvent {
  final int sessionId;
  const RemoteVoiceEvent(this.sessionId);
}

class RemoteVoiceBeginEvent extends RemoteVoiceEvent {
  final String packageName;
  final int sampleRate;
  const RemoteVoiceBeginEvent({
    required int sessionId,
    this.packageName = '',
    this.sampleRate = 8000,
  }) : super(sessionId);
}

class RemoteVoiceEndEvent extends RemoteVoiceEvent {
  const RemoteVoiceEndEvent({required int sessionId}) : super(sessionId);
}

/// Decoded state of an active Android TV input field (RemoteTextFieldStatus).
class RemoteTextFieldStatus {
  final int counterField;
  final String value;
  final int start;
  final int end;
  final int int5;
  final String label;
  final int imeCounter;
  final String appPackage;

  const RemoteTextFieldStatus({
    required this.counterField,
    required this.value,
    this.start = 0,
    this.end = 0,
    this.int5 = 0,
    this.label = '',
    this.imeCounter = 0,
    this.appPackage = '',
  });

  static RemoteTextFieldStatus parse(
    Uint8List bytes, {
    int imeCounter = 0,
    String appPackage = '',
  }) {
    final inner = ProtoReader(bytes).readAll();
    final valueBytes = inner[2]?.bytes;
    final labelBytes = inner[6]?.bytes;
    return RemoteTextFieldStatus(
      counterField: inner[1]?.varint ?? 0,
      value: valueBytes != null ? decodeUtf8(valueBytes) : '',
      start: inner[3]?.varint ?? 0,
      end: inner[4]?.varint ?? 0,
      int5: inner[5]?.varint ?? 0,
      label: labelBytes != null ? decodeUtf8(labelBytes) : '',
      imeCounter: imeCounter,
      appPackage: appPackage,
    );
  }
}

/// Identifies which top-level field an incoming remote message carries,
/// so the client can react (ping -> pong, configure -> set_active, etc.).
class RemoteIncoming {
  final int field; // top-level field number present
  final int? pingVal; // val1 of ping request, if any
  final int? voiceSessionId; // session_id of remote_voice_begin (field 30)
  final String? voicePackageName; // package_name of remote_voice_begin
  final int? voiceSampleRate; // sample_rate from optional voice_config
  final int? voiceEndSessionId; // session_id of remote_voice_end (field 32)
  final RemoteTextFieldStatus? textFieldStatus;
  final int? imeCounter;
  final bool imeHide;

  RemoteIncoming(
    this.field, {
    this.pingVal,
    this.voiceSessionId,
    this.voicePackageName,
    this.voiceSampleRate,
    this.voiceEndSessionId,
    this.textFieldStatus,
    this.imeCounter,
    this.imeHide = false,
  });

  static RemoteIncoming parse(Uint8List bytes) {
    final reader = ProtoReader(bytes);
    int field = 0;
    int? pingVal;
    int? voiceSessionId;
    String? voicePackageName;
    int? voiceSampleRate;
    int? voiceEndSessionId;
    RemoteTextFieldStatus? textFieldStatus;
    int? imeCounter;
    bool imeHide = false;
    while (reader.hasMore) {
      final f = reader.readField();
      field = f.number;
      if (f.number == 8 && f.bytes != null) {
        // remote_ping_request { val1 = 1 }
        final inner = ProtoReader(f.bytes!).readAll();
        pingVal = inner[1]?.varint ?? 1;
      } else if (f.number == 20 && f.bytes != null) {
        // remote_ime_key_inject { app_info=1, text_field_status=2 }
        final inner = ProtoReader(f.bytes!).readAll();
        final appBytes = inner[1]?.bytes;
        String appPkg = '';
        if (appBytes != null) {
          final app = ProtoReader(appBytes).readAll();
          final c = app[1]?.varint;
          if (c != null) imeCounter = c;
          final pkgBytes = app[12]?.bytes;
          if (pkgBytes != null) appPkg = decodeUtf8(pkgBytes);
        }
        final statusBytes = inner[2]?.bytes;
        if (statusBytes != null) {
          textFieldStatus = RemoteTextFieldStatus.parse(
            statusBytes,
            imeCounter: imeCounter ?? 0,
            appPackage: appPkg,
          );
        }
      } else if (f.number == 21 && f.bytes != null) {
        // remote_ime_batch_edit { ime_counter=1, field_counter=2 }
        final inner = ProtoReader(f.bytes!).readAll();
        imeCounter = inner[1]?.varint;
      } else if (f.number == 22 && f.bytes != null) {
        // remote_ime_show_request { remote_app_info=1, remote_text_field_status=2 }
        final inner = ProtoReader(f.bytes!).readAll();
        final appBytes = inner[1]?.bytes;
        String appPkg = '';
        if (appBytes != null) {
          final app = ProtoReader(appBytes).readAll();
          final c = app[1]?.varint;
          if (c != null) imeCounter = c;
          final pkgBytes = app[12]?.bytes;
          if (pkgBytes != null) appPkg = decodeUtf8(pkgBytes);
        }
        final statusBytes = inner[2]?.bytes;
        if (statusBytes != null) {
          textFieldStatus = RemoteTextFieldStatus.parse(
            statusBytes,
            imeCounter: imeCounter ?? 0,
            appPackage: appPkg,
          );
        } else if (appBytes == null && inner.isEmpty) {
          imeHide = true;
        }
      } else if (f.number == 23) {
        // remote_ime_hide_request
        imeHide = true;
      } else if (f.number == 30 && f.bytes != null) {
        // remote_voice_begin { session_id=1, package_name=2, voice_config=3 }
        final inner = ProtoReader(f.bytes!).readAll();
        voiceSessionId = inner[1]?.varint ?? 0;
        final pkgBytes = inner[2]?.bytes;
        if (pkgBytes != null) voicePackageName = decodeUtf8(pkgBytes);
        final cfgBytes = inner[3]?.bytes;
        if (cfgBytes != null) {
          final cfg = ProtoReader(cfgBytes).readAll();
          final sr = cfg[1]?.varint;
          if (sr != null && sr > 0) voiceSampleRate = sr;
        }
      } else if (f.number == 32 && f.bytes != null) {
        // remote_voice_end { session_id = 1 }
        final inner = ProtoReader(f.bytes!).readAll();
        voiceEndSessionId = inner[1]?.varint ?? 0;
      }
    }
    return RemoteIncoming(
      field,
      pingVal: pingVal,
      voiceSessionId: voiceSessionId,
      voicePackageName: voicePackageName,
      voiceSampleRate: voiceSampleRate,
      voiceEndSessionId: voiceEndSessionId,
      textFieldStatus: textFieldStatus,
      imeCounter: imeCounter,
      imeHide: imeHide,
    );
  }
}
