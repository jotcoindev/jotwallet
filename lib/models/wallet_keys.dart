import 'dart:typed_data';

/// Immutable wallet key model for ML-DSA-44 (Dilithium Level 2).
///
/// Key sizes (NIST FIPS 204, DILITHIUM_MODE=2):
/// - Public key:  1,312 bytes
/// - Secret key:  2,560 bytes
/// - Signature:   2,420 bytes
///
/// Wire-compatible with Jotcoin Core src/wallet/pqwallet/pqkeys.h
class WalletKeys {
  /// ML-DSA-44 public key (1312 bytes)
  final Uint8List publicKey;

  /// Bech32m-encoded address (jot1... for mainnet, tjot1... for testnet)
  final String address;

  /// BIP-44 derivation path: m/44'/4869972'/account'/change/index
  final String derivationPath;

  /// Final address index in the HD derivation path
  final int accountIndex;

  /// When this keypair was created
  final DateTime createdAt;

  const WalletKeys({
    required this.publicKey,
    required this.address,
    required this.derivationPath,
    required this.accountIndex,
    required this.createdAt,
  });

  /// ML-DSA-44 constant sizes (must match C++ node)
  static const int pubKeySize = 1312;
  static const int secKeySize = 2560;
  static const int signatureSize = 2420;

  /// BIP-44 coin type for Jotcoin (0x4A4F54)
  static const int coinType = 0x4A4F54;

  /// Seed size for Dilithium keygen
  static const int seedSize = 32;
}

/// Network configuration
enum SoqNetwork {
  mainnet('jot', 'Mainnet', 33601),
  testnet('tjot', 'Testnet', 33603);

  final String hrp;
  final String displayName;
  final int rpcPort;
  const SoqNetwork(this.hrp, this.displayName, this.rpcPort);

  /// Network-aware ticker symbol (tι for testnet, ι for mainnet).
  String get ticker => this == SoqNetwork.mainnet ? 'ι' : 'tι';

  String get addressPrefix => '${hrp}1';

  /// The network whose human-readable part [address] carries, in either
  /// case: everything before the last separator. Null for a string that is
  /// not shaped like an address of either network. The prefix alone is not
  /// enough: a code can put one in front of its own words, and the
  /// validator reads the part before the LAST separator as the network.
  /// Whether the rest is an address is the validator's call.
  static SoqNetwork? ofAddress(String address) {
    final lower = address.trim().toLowerCase();
    final separator = lower.lastIndexOf('1');
    if (separator < 0) return null;
    final hrp = lower.substring(0, separator);
    for (final n in SoqNetwork.values) {
      if (n.hrp == hrp) return n;
    }
    return null;
  }

  /// Network-aware label for UI badges.
  String get networkLabel {
    switch (this) {
      case SoqNetwork.mainnet:  return 'MAINNET';
      case SoqNetwork.testnet: return 'TESTNET';
    }
  }

  /// Network-aware RPC source label for data provenance badges.
  String get rpcLabel {
    switch (this) {
      case SoqNetwork.mainnet:  return 'MAINNET RPC';
      case SoqNetwork.testnet: return 'TESTNET RPC';
    }
  }

  String get genesisHash => switch (this) {
        SoqNetwork.mainnet =>
          '5e75acddb491c5bcdb51e04574cf23ac7eb2778ebc88b20783924569732e7d9d',
        SoqNetwork.testnet =>
          '6bf5c9e898d1d3a592a7711fce36f9ceefbd0443fc1811fc230c932fce05d06d',
      };

  /// Public HTTPS gateway for the selected Jotcoin Core network.
  String get gatewayUrl => switch (this) {
        SoqNetwork.mainnet => const String.fromEnvironment(
            'JOT_MAINNET_URL', defaultValue: 'https://wallet.digitalbronze.org'),
        SoqNetwork.testnet => '',
      };

  Uri gatewayUri([String path = '']) {
    final base = Uri.tryParse(gatewayUrl);
    if (base == null || base.scheme != 'https' || base.host.isEmpty ||
        base.userInfo.isNotEmpty || base.hasQuery || base.hasFragment) {
      throw StateError('Configure an HTTPS gateway for $displayName');
    }
    return Uri.parse('${gatewayUrl.replaceFirst(RegExp(r'/+$'), '')}$path');
  }

  String? get explorerUrl => null;

}

/// Represents a seed phrase for wallet backup/restore
class SeedPhrase {
  /// 24-word BIP-39 mnemonic
  final List<String> words;

  /// Whether the user has confirmed the backup
  final bool backupConfirmed;

  const SeedPhrase({
    required this.words,
    this.backupConfirmed = false,
  });

  /// Pretty-print as numbered list
  String toDisplayString() {
    return words
        .asMap()
        .entries
        .map((e) => '${(e.key + 1).toString().padLeft(2)}. ${e.value}')
        .join('\n');
  }

  /// Reconstruct mnemonic string for crypto operations
  String get mnemonic => words.join(' ');
}
