// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';
import 'package:matrix/encryption/utils/session_key.dart';
import 'package:matrix/matrix.dart';
import 'package:vodozemac/vodozemac.dart' as vod;

class InvalidKeyFileException implements Exception {
  const InvalidKeyFileException();
}

class _DeriveKeysArguments {
  final String passphrase;
  final Uint8List salt;
  final int rounds;

  const _DeriveKeysArguments(this.passphrase, this.salt, this.rounds);
}

/// PBKDF2 with SHA-512. The first 64 byte block is all the file format needs.
Uint8List _deriveKeys(_DeriveKeysArguments arguments) {
  final hmac = crypto.Hmac(crypto.sha512, utf8.encode(arguments.passphrase));
  var block = Uint8List.fromList(
    hmac.convert([...arguments.salt, 0, 0, 0, 1]).bytes,
  );
  final result = Uint8List.fromList(block);
  for (var round = 1; round < arguments.rounds; round++) {
    block = Uint8List.fromList(hmac.convert(block).bytes);
    for (var i = 0; i < result.length; i++) {
      result[i] ^= block[i];
    }
  }
  return result;
}

/// The key file format which all Matrix clients share:
/// https://spec.matrix.org/v1.16/client-server-api/#key-exports
abstract class MegolmKeyFile {
  static const String _header = '-----BEGIN MEGOLM SESSION DATA-----';
  static const String _footer = '-----END MEGOLM SESSION DATA-----';
  static const int _version = 1;
  static const int _defaultRounds = 500000;
  static const int _maxRounds = 10000000;
  static const int _prefixLength = 1 + 16 + 16 + 4;
  static const int _macLength = 32;

  static Future<String> encrypt(
    String plaintext,
    String passphrase, {
    int rounds = _defaultRounds,
  }) async {
    final random = Random.secure();
    Uint8List randomBytes() =>
        Uint8List.fromList(List<int>.generate(16, (_) => random.nextInt(256)));
    final salt = randomBytes();
    final iv = randomBytes();
    // The format requires bit 63 to be zero to work around differences between
    // AES-CTR implementations:
    iv[8] &= 0x7f;

    final keys = await compute(
      _deriveKeys,
      _DeriveKeysArguments(passphrase, salt, rounds),
    );
    final ciphertext = vod.CryptoUtils.aesCtr(
      input: utf8.encode(plaintext),
      key: keys.sublist(0, 32),
      iv: iv,
    );
    final roundBytes = Uint8List(4)
      ..buffer.asByteData().setUint32(0, rounds, Endian.big);
    final data = [_version, ...salt, ...iv, ...roundBytes, ...ciphertext];
    final mac = crypto.Hmac(crypto.sha256, keys.sublist(32)).convert(data);
    final encoded = base64.encode([...data, ...mac.bytes]);
    final lines = [
      for (var i = 0; i < encoded.length; i += 96)
        encoded.substring(i, min(i + 96, encoded.length)),
    ];

    return [_header, ...lines, _footer, ''].join('\n');
  }

  static Future<String> decrypt(String file, String passphrase) async {
    final start = file.indexOf(_header);
    final end = file.indexOf(_footer);
    if (start < 0 || end < start) throw const InvalidKeyFileException();

    final Uint8List data;
    try {
      data = base64.decode(
        base64.normalize(
          file
              .substring(start + _header.length, end)
              .replaceAll(RegExp(r'\s'), ''),
        ),
      );
    } on FormatException catch (_) {
      throw const InvalidKeyFileException();
    }
    if (data.length < _prefixLength + _macLength || data.first != _version) {
      throw const InvalidKeyFileException();
    }

    final rounds = ByteData.sublistView(data).getUint32(33, Endian.big);
    if (rounds < 1 || rounds > _maxRounds) {
      throw const InvalidKeyFileException();
    }

    final keys = await compute(
      _deriveKeys,
      _DeriveKeysArguments(passphrase, data.sublist(1, 17), rounds),
    );
    final content = data.sublist(0, data.length - _macLength);
    final mac = crypto.Hmac(crypto.sha256, keys.sublist(32)).convert(content);
    // Digest compares in constant time:
    if (mac != crypto.Digest(data.sublist(content.length))) {
      throw const InvalidKeyFileException();
    }

    return utf8.decode(
      vod.CryptoUtils.aesCtr(
        input: content.sublist(_prefixLength),
        key: keys.sublist(0, 32),
        iv: data.sublist(17, 33),
      ),
    );
  }
}

extension MegolmKeyFileClientExtension on Client {
  Future<String> exportRoomKeys(String passphrase) async {
    final stored = await database.getAllInboundGroupSessions();
    final sessions = <Map<String, Object?>>[];
    for (final entry in stored) {
      final key = SessionKey.fromDb(entry, userID!);
      final session = key.inboundGroupSession;
      if (session == null) continue;

      sessions.add({
        'algorithm': AlgorithmTypes.megolmV1AesSha2,
        'forwarding_curve25519_key_chain': key.forwardingCurve25519KeyChain,
        'room_id': key.roomId,
        'sender_key': key.senderKey,
        'sender_claimed_keys': key.senderClaimedKeys,
        'session_id': key.sessionId,
        'session_key': session.exportAtFirstKnownIndex(),
      });
    }

    return MegolmKeyFile.encrypt(jsonEncode(sessions), passphrase);
  }

  /// Returns the number of keys which could be read from the file.
  Future<int> importRoomKeys(String file, String passphrase) async {
    final keyManager = encryption?.keyManager;
    if (keyManager == null) throw StateError('Encryption is not available');

    final Object? decoded;
    try {
      decoded = jsonDecode(await MegolmKeyFile.decrypt(file, passphrase));
    } on FormatException catch (_) {
      throw const InvalidKeyFileException();
    }
    if (decoded is! List) throw const InvalidKeyFileException();

    var imported = 0;
    for (final entry in decoded.whereType<Map>()) {
      final json = entry.cast<String, Object?>();
      final roomId = json.tryGet<String>('room_id');
      final sessionId = json.tryGet<String>('session_id');
      final senderKey = json.tryGet<String>('sender_key');
      final sessionKey = json.tryGet<String>('session_key');
      if (json['algorithm'] != AlgorithmTypes.megolmV1AesSha2) continue;
      if (roomId == null ||
          sessionId == null ||
          senderKey == null ||
          sessionKey == null) {
        continue;
      }

      try {
        final session = vod.InboundGroupSession.import(sessionKey);
        if (session.sessionId != sessionId) continue;
      } catch (e) {
        Logs().w('Skip invalid room key in key file', e);
        continue;
      }

      await keyManager.setInboundGroupSession(
        roomId,
        sessionId,
        senderKey,
        json,
        forwarded: true,
        senderClaimedKeys: json
            .tryGetMap<String, Object?>('sender_claimed_keys')
            ?.map((key, value) => MapEntry(key, value.toString())),
      );
      imported++;
    }

    return imported;
  }
}
