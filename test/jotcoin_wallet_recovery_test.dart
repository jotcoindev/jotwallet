import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soqushield/models/wallet_keys.dart';
import 'package:soqushield/providers/wallet_provider.dart';

import 'lite_test_support.dart';

class _OfflineClient implements HttpClient {
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) =>
      throw const SocketException('No network in tests');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _OfflineHttp extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _OfflineClient();
}

Future<WalletState> _boot(ProviderContainer container) async {
  for (var i = 0; i < 100; i++) {
    final state = container.read(walletProvider);
    if (!state.isLoading) return state;
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
  throw StateError('Wallet did not finish loading');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('recovers the Core address and reopens the selected Jotcoin network', () async {
    final fixture = jsonDecode(File('test/derivation.kat.json').readAsStringSync())
        as Map<String, dynamic>;
    final vectors = (fixture['vectors'] as List).cast<Map<String, dynamic>>();
    String addressFor(SoqNetwork network) => vectors.firstWhere(
        (v) => v['network'] == network.name && v['accountIndex'] == 0)['address']
        as String;

    installSecureStorageMock();
    SharedPreferences.setMockInitialValues({});
    HttpOverrides.global = _OfflineHttp();
    addTearDown(() => HttpOverrides.global = null);

    final original = ProviderContainer();
    addTearDown(original.dispose);
    final fresh = await _boot(original);
    expect(fresh.network, SoqNetwork.mainnet);
    final wallet = original.read(walletProvider.notifier);
    await wallet.restoreFromMnemonic(fixture['mnemonic'] as String);
    expect(original.read(walletProvider).address, addressFor(SoqNetwork.mainnet));
    expect(original.read(walletProvider).backupConfirmed, isTrue);

    await wallet.setNetwork(SoqNetwork.testnet);

    final reopened = ProviderContainer();
    addTearDown(reopened.dispose);
    final state = await _boot(reopened);
    expect(state.error, isNull);
    expect(state.network, SoqNetwork.testnet);
    expect(state.address, addressFor(SoqNetwork.testnet));
    expect(state.backupConfirmed, isTrue);
  });
}
