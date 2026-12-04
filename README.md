# ι Wallet

ι Wallet is the Jotcoin Mainnet fork of SoquShield. It creates and restores
24-word BIP-39 wallets, derives `jot1` addresses, and signs JOT payments locally
with ML-DSA-44. The Android app uses the HTTPS gateway at
`wallet.digitalbronze.org` for wallet history, balances, and broadcasting.

See [the Jotcoin gateway setup](gateway/README.md) for the seed node RPC settings,
HTTPS configuration, and Android build command.

## Wallet and recovery

- Create or restore a wallet with a 24-word BIP-39 recovery phrase.
- Exchange JOT using `jot1` addresses and locally signed ML-DSA-44 transactions.
- Share a receive address by QR code and save recipients in the device address book.
- Export an encrypted `.jotbackup` file protected by Argon2id and AES-256-GCM.
- Read Mainnet balances, UTXOs and activity through the HTTPS Jotcoin gateway.

Mainnet is the default. Testnet derives addresses with the `tjot1` prefix.
The public gateway is configured for Mainnet.

## Jotwallet Android release

The Android package is `org.jotcoin.bronzewallet`. Build `1.0.0+37` is
prepared for the [Jotwallet releases page](https://github.com/jotcoindev/jotwallet/releases).

Check the APK against the published file checksum and verify its signing certificate.

```sh
sha256sum jotwallet-v1.0.0-build37.apk
apksigner verify --print-certs jotwallet-v1.0.0-build37.apk
```

The expected Jotwallet signing certificate SHA-256 is
`5b65fe78a26c61f87ba176284645fdb2f716577decfac054d599bab2aa2b7ca9`.

## Build from source

Flutter 3.41 (Dart 3.11), Xcode with CocoaPods for iOS, the Android SDK and NDK for Android, and a C compiler. The ML-DSA-44 library is compiled from `native/dilithium` by the native-assets build hook in `hook/build.dart`; nothing is downloaded at build time.

```sh
flutter pub get
sh native/dilithium/build_cli_dylib.sh    # once: the host library the test suite loads
flutter analyze
flutter test
flutter build apk --debug                 # a release build refuses without a keystore named in android/key.properties
```

## Layout

```
lib/
├── main.dart, router.dart, app_version.dart
├── screens/        splash, auth (welcome, create, lock, seed backup, seed restore,
│                   risk disclosure), home, send, receive, activity, network,
│                   settings, guide, shell
├── providers/      wallet, auth, session, network stats
├── services/       key derivation, secure storage, backup, RPC, ElectrumX balance,
│                   UTXO tracking, transaction builder, history, network weather
├── crypto/         the Dilithium FFI binding, XMSS/WOTS (the backup format)
├── guide/          the Field Manual content
└── theme/          the instrument language, figures, motion, colours
test/               unit and widget tests, including the key-derivation known-answer vectors
integration_test/   simulator drives of the real app
native/dilithium/   the node's ML-DSA-44 C sources
hook/               the native-assets build hook
android/, ios/      the platform projects
```

`test/derivation_kat_test.dart` pins the key derivation to the vectors the node produces, so the same 24 words give the same address in the app, in the node and in the SOQUPOOL console.

## License

MIT License. Copyright © 2026 Soqucoin Labs Inc.
