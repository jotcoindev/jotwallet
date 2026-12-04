import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:bip39/bip39.dart' as bip39;
import 'package:pointycastle/export.dart';
import '../models/wallet_keys.dart';
import '../services/secure_storage_service.dart';

/// Jotcoin wallet backup encrypted with Argon2id and AES-256-GCM.
class BackupService {
  static const _magic = [0x4a, 0x4f, 0x54, 0x42]; // JOTB
  static const _version = 1;
  static const argonMemoryKiB = 64 * 1024;
  static const argonIterations = 3;
  static const argonLanes = 1;

  static const keyLength = 32; // AES-256

  /// Minimum password length for a new backup.
  static const minPasswordLength = 12;

  final SecureStorageService _storage;

  BackupService(this._storage);

  /// Export wallet data as an encrypted `.jotbackup` byte array.
  ///
  /// The [password] must be at least [minPasswordLength] characters. It is
  /// used to derive the AES-256 key via Argon2id.
  ///
  /// Returns the encrypted backup bytes, or null if no wallet exists.
  Future<Uint8List?> exportBackup(String password) async {
    if (password.length < minPasswordLength) {
      throw BackupException(
          'Password must be at least $minPasswordLength characters');
    }

    // Gather wallet data
    final mnemonic = await _storage.readMnemonic();
    if (mnemonic == null) return null;

    final address = await _storage.readAddress();
    final network = await _storage.readNetwork();
    final accountIndex = await _storage.readAccountIndex();

    final payload = json.encode({
      'mnemonic': mnemonic,
      'address': address,
      'network': network.name,
      'genesis': network.genesisHash,
      'accountIndex': accountIndex,
      'exportedAt': DateTime.now().toIso8601String(),
    });

    // A3-02: Generate random salt and nonce using platform CSPRNG.
    // SECURITY FIX: Previous code seeded FortunaRandom with
    // DateTime.now().microsecond % 256 — producing only 256 possible seeds.
    // Now uses dart:math Random.secure() which delegates to the OS CSPRNG
    // (/dev/urandom on iOS/Android, CryptGenRandom on Windows).
    final secureRandom = math.Random.secure();
    final salt = Uint8List.fromList(
      List.generate(32, (_) => secureRandom.nextInt(256)),
    );
    final nonce = Uint8List.fromList(
      List.generate(12, (_) => secureRandom.nextInt(256)),
    );

    final key = await Isolate.run(() => deriveBackupKey(password, salt));
    final plaintext = Uint8List.fromList(utf8.encode(payload));
    final Uint8List ciphertext;
    try {
      final cipher = GCMBlockCipher(AESEngine())
        ..init(true, AEADParameters(KeyParameter(key), 128, nonce, Uint8List(0)));
      ciphertext = cipher.process(plaintext);
    } finally {
      plaintext.fillRange(0, plaintext.length, 0);
      key.fillRange(0, key.length, 0);
    }

    // Build file: magic + version + salt + nonce + ciphertext
    final buf = BytesBuilder();
    buf.add(_magic);
    buf.addByte(_version);
    buf.add(salt);
    buf.add(nonce);
    buf.add(ciphertext);

    return buf.toBytes();
  }

  /// Import wallet data from an encrypted `.jotbackup` file.
  ///
  /// Returns the validated recovery phrase. Wallet storage is updated by
  /// the normal mnemonic restore flow after user confirmation.
  Future<String> importBackup(Uint8List fileBytes, String password) async {
    // Validate format
    if (fileBytes.length <= 49 + 16) {
      throw BackupException('File too small to be a valid backup');
    }

    // Check magic bytes
    if (fileBytes[0] != _magic[0] ||
        fileBytes[1] != _magic[1] ||
        fileBytes[2] != _magic[2] ||
        fileBytes[3] != _magic[3]) {
      throw BackupException('Not a valid .jotbackup file');
    }

    final version = fileBytes[4];
    if (version != _version) {
      throw BackupException('Unsupported backup version: $version');
    }

    // Extract components
    final salt = fileBytes.sublist(5, 37);
    final nonce = fileBytes.sublist(37, 49);
    final ciphertext = fileBytes.sublist(49);

    // Off the UI isolate, as the export is: import pays the same cost.
    final key =
        await Isolate.run(() => deriveBackupKey(password, salt));

    // Decrypt
    try {
      final cipher = GCMBlockCipher(AESEngine())
        ..init(
          false, // decrypt
          AEADParameters(
            KeyParameter(key),
            128,
            nonce,
            Uint8List(0),
          ),
        );

      final plaintext = cipher.process(Uint8List.fromList(ciphertext));
      final Map<String, dynamic> payload;
      try {
        payload = json.decode(utf8.decode(plaintext)) as Map<String, dynamic>;
      } finally {
        plaintext.fillRange(0, plaintext.length, 0);
      }

      final mnemonic = payload['mnemonic'] as String?;
      if (mnemonic == null || !bip39.validateMnemonic(mnemonic)) {
        throw const BackupException('Backup file contains an invalid recovery phrase');
      }
      final matchesNetwork = SoqNetwork.values.any((network) =>
          payload['network'] == network.name &&
          payload['genesis'] == network.genesisHash);
      if (!matchesNetwork) {
        throw const BackupException('Backup file is for a different Jotcoin chain');
      }

      return mnemonic;
    } catch (e) {
      if (e is BackupException) rethrow;
      throw const BackupException('Decryption failed — wrong password?');
    } finally {
      key.fillRange(0, key.length, 0);
    }
  }

}

/// Backup operation error.
class BackupException implements Exception {
  final String message;
  const BackupException(this.message);

  @override
  String toString() => 'BackupException: $message';
}

/// Derive an AES-256 key using Argon2id with 64 MiB, 3 passes and one lane.
Uint8List deriveBackupKey(String password, Uint8List salt) {
  final pw = Uint8List.fromList(utf8.encode(password));
  try {
    final argon2 = Argon2BytesGenerator()
      ..init(Argon2Parameters(
        Argon2Parameters.ARGON2_id,
        salt,
        version: Argon2Parameters.ARGON2_VERSION_13,
        iterations: BackupService.argonIterations,
        memory: BackupService.argonMemoryKiB,
        lanes: BackupService.argonLanes,
        desiredKeyLength: BackupService.keyLength,
      ));
    final out = Uint8List(BackupService.keyLength);
    argon2.deriveKey(pw, 0, out, 0);
    return out;
  } finally {
    // The password bytes are the input to the only thing guarding the seed.
    pw.fillRange(0, pw.length, 0);
  }
}
