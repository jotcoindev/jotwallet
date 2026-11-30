import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:soqushield/services/key_service.dart';
import 'package:soqushield/models/wallet_keys.dart';

// Known-answer vectors generated with Jotcoin Core ML-DSA-44.
void main() {
  test('KeyService matches the canonical derivation vectors', () async {
    final kat = jsonDecode(File('test/derivation.kat.json').readAsStringSync())
        as Map<String, dynamic>;
    final mnemonic = kat['mnemonic'] as String;
    final ks = KeyService();
    expect(ks.validateMnemonic(mnemonic), isTrue);
    final seed = SeedPhrase(words: mnemonic.split(' '), backupConfirmed: true);

    for (final v in (kat['vectors'] as List).cast<Map<String, dynamic>>()) {
      final keys = await ks.deriveFromMnemonic(
        seed,
        network: v['network'] == 'mainnet' ? SoqNetwork.mainnet : SoqNetwork.testnet,
        accountIndex: v['accountIndex'] as int,
      );
      expect(keys.address, v['address'],
          reason: 'DERIVATION DRIFT: ${v['network']} idx${v['accountIndex']} — '
              'app no longer matches the node/web canonical address');
    }
  });
}
