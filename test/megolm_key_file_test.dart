// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/megolm_key_file.dart';
import 'package:flutter_test/flutter_test.dart';

import 'utils/set_up_vodozemac.dart';

void main() {
  setUpAll(setUpVodozemac);

  const passphrase = '1234';

  test('reads a file which was created with Python', () async {
    const file =
        '-----BEGIN MEGOLM SESSION DATA-----\n'
        'AQABAgMEBQYHCAkKCwwNDg8QERITFBUWFxgZGhscHR4fAAAD6FzhL6d7EAGtQlXExp/DVswAFRvsRHGMFBruWF07DVcJA2wMwwwR7l3eh9f0G7y1ZDKcG3VSxq1Q09bgfpY/ag==\n'
        '-----END MEGOLM SESSION DATA-----\n';
    expect(
      await MegolmKeyFile.decrypt(file, 'correct horse'),
      '[{"room_id":"!ü:example.org"}]',
    );
  });

  test('round trip', () async {
    final file = await MegolmKeyFile.encrypt(
      '[{"room_id":"!ü"}]',
      passphrase,
      rounds: 10,
    );
    expect(await MegolmKeyFile.decrypt(file, passphrase), '[{"room_id":"!ü"}]');
  });

  test('rejects a wrong passphrase, changed data and other files', () async {
    final file = await MegolmKeyFile.encrypt('[]', passphrase, rounds: 10);
    final lines = file.split('\n');
    final changed = [
      lines[0],
      lines[1].replaceRange(60, 61, lines[1][60] == 'A' ? 'B' : 'A'),
      ...lines.skip(2),
    ].join('\n');

    for (final (content, secret) in [
      (file, 'wrong'),
      (changed, passphrase),
      ('hello', passphrase),
    ]) {
      await expectLater(
        MegolmKeyFile.decrypt(content, secret),
        throwsA(isA<InvalidKeyFileException>()),
      );
    }
  });
}
