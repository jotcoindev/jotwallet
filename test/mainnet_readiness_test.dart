import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:soqushield/app_version.dart';
import 'package:soqushield/models/wallet_keys.dart';
import 'package:soqushield/services/rpc_service.dart';

/// Mainnet-readiness pins (bead m4f P1/P2): the handful of places where a
/// wrong value silently ships a broken mainnet client.
void main() {
  group('Endpoint truth', () {
    test('only mainnet can be configured for live gateway calls', () {
      expect(RpcService.hostFor(SoqNetwork.testnet), isEmpty);
      expect(() => SoqNetwork.testnet.gatewayUri(), throwsStateError);
    });
    test('RPC and wallet REST use the same configured mainnet origin', () {
      const url = String.fromEnvironment(
        'JOT_MAINNET_URL', defaultValue: 'https://wallet.digitalbronze.org');
      expect(SoqNetwork.mainnet.gatewayUrl, url);
      if (url.isEmpty) {
        expect(() => SoqNetwork.mainnet.gatewayUri('/health'), throwsStateError);
      } else {
        final health = SoqNetwork.mainnet.gatewayUri('/health');
        expect(health.scheme, 'https');
        expect(RpcService.hostFor(SoqNetwork.mainnet), health.host);
      }
    });
  });

  group('Version drift', () {
    test('kAppVersion matches pubspec.yaml', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      final m = RegExp(r'^version:\s*([\d.]+)', multiLine: true)
          .firstMatch(pubspec)!;
      expect(kAppVersion, 'v${m.group(1)}');
    });
  });
}
