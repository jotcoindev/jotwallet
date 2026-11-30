// Copyright 2026 Soqucoin Labs Inc.

/// Mainnet and testnet subsidy display from Jotcoin Core's chainparams.cpp
/// and GetJotcoinBlockSubsidy in jotcoin.cpp.
class Emission {
  Emission._();

  static const int reductionInterval = 840960;
  static const Duration targetSpacing = Duration(milliseconds: 37500);

  static double subsidyAt(int height) {
    final epoch = height <= 0 ? 0 : (height - 1) ~/ reductionInterval;
    return epoch < 11 ? (99 - 9 * epoch) / 100 : 0.01;
  }

  static int? nextChangeAfter(int height) {
    final epoch = height <= 0 ? 0 : (height - 1) ~/ reductionInterval;
    return epoch < 11 ? (epoch + 1) * reductionInterval + 1 : null;
  }

  static Duration timeBetween(int from, int to) =>
      targetSpacing * (to - from).clamp(0, 1 << 40);
}
