import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:soqushield/models/wallet_keys.dart';
import 'package:soqushield/services/backup_service.dart';
import 'package:soqushield/services/secure_storage_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'lite_test_support.dart';

const _mnemonic =
    'abandon abandon abandon abandon abandon abandon abandon abandon '
    'abandon abandon abandon abandon abandon abandon abandon abandon '
    'abandon abandon abandon abandon abandon abandon abandon art';

const _password = 'a-long-enough-passphrase';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('BackupService - Format Validation', () {
    // The minimum-length boundary below reaches the storage read, so the
    // in-memory secure storage has to be in place for this group too.
    setUp(installSecureStorageMock);

    test('importBackup rejects too-small files', () async {
      final backup = BackupService(SecureStorageService(
        storage: const FlutterSecureStorage(),
      ));

      expect(
        () => backup.importBackup(Uint8List(10), 'password123'),
        throwsA(isA<BackupException>().having(
          (e) => e.message,
          'message',
          contains('too small'),
        )),
      );
    });

    test('importBackup rejects wrong magic bytes', () async {
      final backup = BackupService(SecureStorageService(
        storage: const FlutterSecureStorage(),
      ));

      final badFile = Uint8List(100);
      badFile[0] = 0xFF; // Wrong magic

      expect(
        () => backup.importBackup(badFile, 'password123'),
        throwsA(isA<BackupException>().having(
          (e) => e.message,
          'message',
          contains('Not a valid'),
        )),
      );
    });

    test('importBackup rejects wrong version', () async {
      final backup = BackupService(SecureStorageService(
        storage: const FlutterSecureStorage(),
      ));

      final badFile = Uint8List(100);
      badFile[0] = 0x4a; // J
      badFile[1] = 0x4F; // O
      badFile[2] = 0x54; // T
      badFile[3] = 0x42; // B
      badFile[4] = 0xFF; // Wrong version

      expect(
        () => backup.importBackup(badFile, 'password123'),
        throwsA(isA<BackupException>().having(
          (e) => e.message,
          'message',
          contains('Unsupported backup version'),
        )),
      );
    });

    test('exportBackup rejects a password shorter than the minimum', () async {
      final backup = BackupService(SecureStorageService(
        storage: const FlutterSecureStorage(),
      ));

      expect(
        () => backup.exportBackup('short'),
        throwsA(isA<BackupException>().having((e) => e.message, 'message',
            contains('at least ${BackupService.minPasswordLength}'))),
      );
      // The boundary itself: one short fails, exactly the minimum is allowed
      // through to the storage read (which returns null — no wallet here).
      expect(
        () => backup.exportBackup('x' * (BackupService.minPasswordLength - 1)),
        throwsA(isA<BackupException>()),
      );
      await expectLater(
          backup.exportBackup('x' * BackupService.minPasswordLength),
          completion(isNull));
    });
  });

  group('the file this wallet writes today', () {
    late BackupService backup;

    setUp(() async {
      installSecureStorageMock();
      final storage = SecureStorageService();
      await storage.storeWallet(
        mnemonic: _mnemonic,
        keys: WalletKeys(
          publicKey: Uint8List(WalletKeys.pubKeySize),
          address: 'jot1p33s07uwdav4jz2xzmqksp5yajwzsvdzrr05qwkd8snwsx90k92aq3ph4sq',
          derivationPath: "m/44'/4869972'/0'/0/0",
          accountIndex: 0,
          createdAt: DateTime(2026, 1, 1),
        ),
        network: SoqNetwork.mainnet,
      );
      backup = BackupService(storage);
    });

    test('has the native JOTB header and round-trips', () async {
      final bytes = (await backup.exportBackup(_password))!;
      expect(bytes.sublist(0, 4), [0x4a, 0x4f, 0x54, 0x42]);
      expect(bytes[4], 1);

      expect(await backup.importBackup(bytes, _password), _mnemonic);
    });

    test('a wrong password does not open it', () async {
      final bytes = (await backup.exportBackup(_password))!;
      await expectLater(
        backup.importBackup(bytes, '${_password}x'),
        throwsA(isA<BackupException>()
            .having((e) => e.message, 'message', contains('wrong password'))),
      );
    });

    test('salt and nonce are fresh on every export', () async {
      final a = (await backup.exportBackup(_password))!;
      final b = (await backup.exportBackup(_password))!;
      expect(a.sublist(5, 37), isNot(b.sublist(5, 37)), reason: 'salt');
      expect(a.sublist(37, 49), isNot(b.sublist(37, 49)), reason: 'nonce');
    });

    test('a flipped ciphertext byte is rejected, not silently accepted',
        () async {
      final bytes = (await backup.exportBackup(_password))!;
      bytes[bytes.length - 20] ^= 0xFF;
      await expectLater(
          backup.importBackup(bytes, _password), throwsA(isA<BackupException>()));
    });
  });

  group('BackupException', () {
    test('toString includes message', () {
      const err = BackupException('test error');
      expect(err.toString(), contains('test error'));
    });
  });

  group('Argon2id key derivation', () {
    // ⛔ A KNOWN-ANSWER TEST, not a round trip. Round-tripping through one
    // implementation still passes if the parameters are weakened or the
    // algorithm swapped, which is exactly the failure worth catching: it
    // would change the key for every encrypted backup.
    //
    // The vector below was produced by argon2-cffi 25.1.0 (the reference C
    // library), independently of pointycastle:
    //
    //   hash_secret_raw(secret=b'correct horse battery staple',
    //                   salt=bytes(range(32)), time_cost=3,
    //                   memory_cost=65536, parallelism=1, hash_len=32,
    //                   type=Type.ID, version=19)
    test('matches a vector from the reference C implementation', () {
      final salt = Uint8List.fromList(List.generate(32, (i) => i));
      final key = deriveBackupKey(
          'correct horse battery staple', salt);
      expect(
        key.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
        '6ed12d7d594a6ae56c7ad1725982ae0d41317bd2b239dd1e0916d913d4da0757',
      );
    });

    test('the profile constants are the ones OWASP recommends', () {
      expect(BackupService.argonMemoryKiB, 64 * 1024);
      expect(BackupService.argonIterations, 3);
      expect(BackupService.argonLanes, 1);
      expect(BackupService.keyLength, 32);
    });

  });
}
