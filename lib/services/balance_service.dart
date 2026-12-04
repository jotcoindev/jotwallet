import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/txid.dart';
import '../models/utxo.dart';
import '../models/wallet_keys.dart';

/// Wallet data from the HTTPS Jotcoin gateway.
class BalanceService {
  final http.Client _client;
  SoqNetwork _network;

  BalanceService({http.Client? client, SoqNetwork network = SoqNetwork.mainnet})
      : _client = client ?? http.Client(),
        _network = network;

  void setNetwork(SoqNetwork network) => _network = network;

  /// Fetch confirmed and pending JOT amounts in jotoshis.
  Future<BalanceResult> getBalance(String address) async {
    final data = await _get('/api/v2/balance/$address');
    return BalanceResult(
      confirmedSat: data['confirmed'] as int,
      unconfirmedSat: data['unconfirmed'] as int,
    );
  }

  /// Fetch all UTXOs for an address — ready for coin selection.
  /// Returns a list of [Utxo] objects compatible with [UtxoService].
  Future<List<Utxo>> getUtxos(String address) async {
    final data = await _get('/api/v2/utxos/$address');
    final utxoList = data['utxos'] as List<dynamic>? ?? [];

    // Derive the scriptPubKey from the Bech32m address.
    // For witness v1: OP_1 (0x51) + PUSH_32 (0x20) + 32-byte program.
    final spkHex = _addressToScriptPubKeyHex(address);
    return utxoList.map((u) {
      final map = u as Map<String, dynamic>;
      final valueSat = map['value'] as int;
      return Utxo(
        txid: map['txid'] as String,
        vout: map['vout'] as int,
        value: valueSat / 100000000,
        valueSat: valueSat,
        scriptPubKey: spkHex,
        address: address,
        height: map['height'] as int,
        confirmations: map['confirmations'] as int? ?? 0,
      );
    }).toList();
  }

  /// Fetch a transaction's raw hex — parsed locally to rebuild history
  /// after a seed restore (bead m4f P2).
  Future<String> getRawTransaction(String txid) async {
    // The id comes from the history service; anything else would steer the
    // request path (a '../' segment resolves to another route on the host).
    if (!isTxid(txid)) throw const FormatException('not a transaction id');
    final data = await _get('/api/v2/tx/$txid');
    final raw = data['data'] as String?;
    if (raw == null || raw.isEmpty) {
      throw Exception('empty raw tx for $txid');
    }
    return raw;
  }

  /// Fetch full transaction history for the Activity feed.
  Future<List<TxHistoryEntry>> getHistory(String address) async {
    final data = await _get('/api/v2/history/$address');
    final txList = data['transactions'] as List<dynamic>? ?? [];
    return txList.map((t) {
      final map = t as Map<String, dynamic>;
      return TxHistoryEntry(
        txid: map['txid'] as String,
        height: map['height'] as int? ?? 0,
        confirmed: map['confirmed'] as bool? ?? false,
      );
    }).toList();
  }

  /// Get current chain tip height.
  Future<int> getChainTip() async {
    final network = _network;
    final data = await _get('/api/v2/tip');
    if (data['genesis'] != network.genesisHash) {
      throw StateError('Jotcoin chain identity mismatch');
    }
    return data['height'] as int;
  }

  /// Broadcast a raw signed transaction.
  Future<String> broadcastTx(String rawTxHex) async {
    final response = await _client.post(
      _network.gatewayUri('/api/v2/tx/broadcast'),
      headers: {'Content-Type': 'application/json'},
      body: json.encode({'raw_tx': rawTxHex}),
    ).timeout(const Duration(seconds: 15));

    if (response.statusCode == 200) {
      final data = json.decode(response.body) as Map<String, dynamic>;
      return data['txid'] as String;
    }
    throw Exception('Broadcast failed: ${response.statusCode} ${response.body}');
  }

  /// Check API health (ElectrumX connectivity).
  Future<bool> isHealthy() async {
    try {
      final data = await _get('/health');
      return data['status'] == 'ok';
    } catch (_) {
      return false;
    }
  }

  /// Retry a transient read failure once. Broadcasts use a separate path.
  Future<Map<String, dynamic>> _get(String path) async {
    final uri = _network.gatewayUri(path);
    Future<http.Response> request() => _client.get(uri)
        .timeout(const Duration(seconds: 10));

    Future<http.Response> read() async {
      try {
        final response = await request();
        if (!const {502, 503, 504}.contains(response.statusCode)) {
          return response;
        }
      } on TimeoutException {
        // Retry timed out reads.
      } on http.ClientException {
        // Retry transport failures.
      }
      return request();
    }

    final response = await read();
    if (response.statusCode != 200) {
      throw StateError('Jotcoin gateway returned HTTP ${response.statusCode}');
    }
    return json.decode(response.body) as Map<String, dynamic>;
  }

  /// Convert a Bech32m address (tjot1p...) to a scriptPubKey hex string.
  ///
  /// For witness v1: OP_1 (0x51) + PUSH_32 (0x20) + 32-byte witness program.
  /// This is deterministic — the same address always produces the same
  /// scriptPubKey, so we don't need ElectrumX or the node to tell us.
  ///
  /// Used by getUtxos() to populate the scriptPubKey field that TxBuilder
  /// needs for sighash computation during transaction signing.
  static String _addressToScriptPubKeyHex(String address) {
    const charset = 'qpzry9x8gf2tvdw0s3jn54khce6mua7l';
    final pos = address.lastIndexOf('1');
    final data = address
        .substring(pos + 1)
        .split('')
        .map((c) => charset.indexOf(c))
        .toList();

    // Remove checksum (last 6 chars)
    final payload = data.sublist(0, data.length - 6);

    // Convert from 5-bit to 8-bit (skip witness version byte)
    final witnessVersion = payload[0];
    final program = _convertBits(payload.sublist(1), 5, 8, pad: false);

    // Build scriptPubKey: OP_<version> PUSH_<len> <program>
    final opVersion = witnessVersion == 0 ? 0x00 : 0x50 + witnessVersion;
    final bytes = [opVersion, program.length, ...program];

    // Convert to hex string
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  /// Convert between bit-width encodings (5-bit Bech32 ↔ 8-bit bytes).
  static List<int> _convertBits(List<int> data, int fromBits, int toBits,
      {bool pad = true}) {
    var acc = 0;
    var bits = 0;
    final result = <int>[];
    final maxv = (1 << toBits) - 1;

    for (final value in data) {
      acc = (acc << fromBits) | value;
      bits += fromBits;
      while (bits >= toBits) {
        bits -= toBits;
        result.add((acc >> bits) & maxv);
      }
    }

    if (pad && bits > 0) {
      result.add((acc << (toBits - bits)) & maxv);
    }

    return result;
  }
}

/// Balance query result with both satoshi and ι denomination.
class BalanceResult {
  final int confirmedSat;
  final int unconfirmedSat;
  const BalanceResult({
    required this.confirmedSat,
    required this.unconfirmedSat,
  });

  double get confirmedSoq => confirmedSat / 100000000;
  double get unconfirmedSoq => unconfirmedSat / 100000000;
  double get totalSoq => confirmedSoq + unconfirmedSoq;
  int get totalSat => confirmedSat + unconfirmedSat;
}

/// Transaction history entry from ElectrumX.
class TxHistoryEntry {
  final String txid;
  final int height;
  final bool confirmed;

  int confirmationsAt(int tipHeight) =>
      confirmed && height > 0 && tipHeight >= height ? tipHeight - height + 1 : 0;

  const TxHistoryEntry({
    required this.txid,
    required this.height,
    required this.confirmed,
  });
}
