import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:soqushield/services/key_service.dart';
import 'package:soqushield/models/wallet_keys.dart';

// Known-answer vectors generated with Jotcoin Core ML-DSA-44.
void main() {
  test('KeyService matches the Jotcoin Core derivation vectors', () async {
    final kat = jsonDecode(File('test/derivation.kat.json').readAsStringSync())
        as Map<String, dynamic>;
    final mnemonic = kat['mnemonic'] as String;
    final ks = KeyService();
    expect(ks.validateMnemonic(mnemonic), isTrue);
    final seed = SeedPhrase(words: mnemonic.split(' '), backupConfirmed: true);

    for (final v in (kat['vectors'] as List).cast<Map<String, dynamic>>()) {
      final network = SoqNetwork.values.byName(v['network'] as String);
      final index = v['accountIndex'] as int;
      final account = (v['account'] as int?) ?? 0;
      final change = (v['change'] as int?) ?? 0;
      final keys = await ks.deriveFromMnemonic(
        seed,
        network: network,
        accountIndex: index,
        account: account,
        change: change,
      );
      expect(keys.address, v['address']);
      expect(keys.derivationPath, "m/44'/4869972'/${account}'/$change/$index");
      final (pk, sk) = await ks.deriveNativeKeyPair(
        seed, accountIndex: index, account: account, change: change,
      );
      try {
        expect(pk, keys.publicKey);
      } finally {
        sk.fillRange(0, sk.length, 0);
      }
    }
  });
}
