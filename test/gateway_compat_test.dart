import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:soqushield/models/wallet_keys.dart';
import 'package:soqushield/services/rpc_service.dart';
import 'package:soqushield/services/balance_service.dart';

const genesis =
    '5e75acddb491c5bcdb51e04574cf23ac7eb2778ebc88b20783924569732e7d9d';

void main() {
  test('matches the Core mainnet address prefix and genesis', () {
    expect(SoqNetwork.mainnet.hrp, 'jot');
    expect(SoqNetwork.mainnet.genesisHash, genesis);
  });

  test('checks genesis before sending only the signed payload', () async {
    final methods = <String>[];
    final rpc = RpcService(
      client: MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final method = body['method'] as String;
        methods.add(method);
        expect(request.url.scheme, 'https');
        expect(body['params'], method == 'getblockhash' ? [0] : ['abcd']);
        return http.Response(
          jsonEncode({
            'result': method == 'getblockhash' ? genesis : 'txid',
            'error': null,
          }),
          200,
        );
      }),
    );
    addTearDown(rpc.dispose);

    expect(await rpc.sendRawTransaction('abcd'), 'txid');
    expect(methods, ['getblockhash', 'sendrawtransaction']);
  });

  test('blocks broadcasting to an incorrect chain', () async {
    final rpc = RpcService(
      client: MockClient((request) async {
        expect(jsonDecode(request.body)['method'], 'getblockhash');
        return http.Response('{"result":"old-genesis","error":null}', 200);
      }),
    );
    addTearDown(rpc.dispose);

    await expectLater(
      rpc.sendRawTransaction('abcd'),
      throwsA(
        isA<RpcException>().having(
          (error) => error.message,
          'message',
          'Jotcoin chain identity mismatch',
        ),
      ),
    );
  });

  test('preserves a text gateway error and HTTP status', () async {
    final rpc = RpcService(
      client: MockClient(
        (_) async => http.Response('{"error":"Jotcoin RPC unavailable"}', 503),
      ),
    );
    addTearDown(rpc.dispose);

    await expectLater(
      rpc.getBlockCount(),
      throwsA(
        isA<RpcException>()
            .having((error) => error.code, 'code', 503)
            .having(
              (error) => error.message,
              'message',
              'Jotcoin RPC unavailable',
            ),
      ),
    );
  });
  test('reads native jotoshis and validates the indexed chain', () async {
    const address =
        'jot1p33s07uwdav4jz2xzmqksp5yajwzsvdzrr05qwkd8snwsx90k92aq3ph4sq';
    var tipGenesis = genesis;
    final service = BalanceService(
      client: MockClient((request) async {
        final response = switch (request.url.pathSegments) {
          ['api', 'v2', 'balance', address] => {
              'confirmed': 120000001,
              'unconfirmed': -10000000,
            },
          ['api', 'v2', 'utxos', address] => {
              'utxos': [
                {
                  'txid': 'ab' * 32,
                  'vout': 0,
                  'value': 120000001,
                  'height': 9,
                  'confirmations': 2,
                },
              ],
            },
          ['api', 'v2', 'tip'] => {'height': 10, 'genesis': tipGenesis},
          _ => throw StateError('Unexpected URL ${request.url}'),
        };
        return http.Response(jsonEncode(response), 200);
      }),
    );

    final balance = await service.getBalance(address);
    expect(balance.confirmedSat, 120000001);
    expect(balance.confirmedSoq, 1.20000001);
    expect(balance.unconfirmedSat, -10000000);
    final utxo = (await service.getUtxos(address)).single;
    expect(utxo.valueSat, balance.confirmedSat);
    expect(utxo.scriptPubKey, startsWith('5120'));
    expect(await service.getChainTip(), 10);
    tipGenesis = 'wrong-genesis';
    await expectLater(service.getChainTip(), throwsStateError);
  });

  test('retries a transient read and handles a reorg to mempool', () async {
    var calls = 0;
    final service = BalanceService(
      client: MockClient((request) async {
        expect(request.url.path, startsWith('/api/v2/history/'));
        calls++;
        if (calls == 1) return http.Response('{}', 503);
        return http.Response(
          jsonEncode({
            'transactions': [
              {
                'txid': 'a' * 64,
                'height': calls == 2 ? 10 : 0,
                'confirmed': calls == 2,
              },
            ],
          }),
          200,
        );
      }),
    );
    expect(
      (await service.getHistory('jot1fixture')).single.confirmationsAt(12),
      3,
    );
    expect(
      (await service.getHistory('jot1fixture')).single.confirmationsAt(12),
      0,
    );
    expect(calls, 3);
  });
}
