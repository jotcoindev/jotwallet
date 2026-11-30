// Copyright 2026 Soqucoin Labs Inc.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../theme/instrument.dart';
import '../../theme/fmt.dart';
import '../../models/wallet_keys.dart';
import '../../providers/display_prefs_provider.dart';
import '../../providers/price_provider.dart';
import '../../providers/launch_state_provider.dart';
import '../../providers/wallet_provider.dart';
import '../../providers/network_provider.dart';
import '../../providers/weather_provider.dart';
import '../../services/weather_service.dart';

/// The one-time notice after the move to Mainnet (build 27): why the wallet
/// now opens on Mainnet and how a pool's payout wallet relates to this
/// one. Shown until the member dismisses it; the dismissal persists.
class _MainnetSwitchNotice extends StatelessWidget {
  const _MainnetSwitchNotice({required this.onDismiss});

  final VoidCallback onDismiss;

  static const _text =
      'This wallet uses Jotcoin Mainnet. Share your new '
      'ι address with anyone who sends payments or mining payouts.';

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('mainnet-switch-notice'),
      margin: const EdgeInsets.only(top: 8, bottom: 14),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
      decoration: BoxDecoration(
        color: Instrument.void2,
        border: Border.all(color: Instrument.lineHi),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('MAINNET IS LIVE', style: Instrument.eyebrow(size: 10)),
          const SizedBox(height: 8),
          const Text(
            _text,
            style: TextStyle(
              color: Instrument.readout,
              fontSize: 12.5,
              height: 1.4,
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              key: const Key('mainnet-switch-notice-dismiss'),
              onPressed: onDismiss,
              style: TextButton.styleFrom(foregroundColor: Instrument.signal),
              child: const Text('GOT IT'),
            ),
          ),
        ],
      ),
    );
  }
}

class HomePilotScreen extends ConsumerStatefulWidget {
  const HomePilotScreen({super.key});
  @override
  ConsumerState<HomePilotScreen> createState() => _HomePilotScreenState();
}

class _HomePilotScreenState extends ConsumerState<HomePilotScreen> {
  void _toggleMask() {
    HapticFeedback.selectionClick();
    ref.read(displayPrefsProvider.notifier).toggleHideBalances();
  }

  Future<void> _refresh() async {
    await ref.read(walletProvider.notifier).refreshBalance();
  }

  @override
  Widget build(BuildContext context) {
    final wallet = ref.watch(walletProvider);
    final statsAsync = ref.watch(networkStatsProvider);

    // Never bounce while loading from storage.
    if (wallet.isLoading) return _loading();
    if (!wallet.hasWallet) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) context.go('/welcome');
      });
      return _loading();
    }

    final (statusText, statusColor) = statsAsync.when(
      data: (stats) => stats.reachable
          ? ('JOTCOIN · LIVE', Instrument.signal)
          : ('JOTCOIN · OFFLINE', Instrument.faint),
      loading: () => ('JOTCOIN · SYNCING', Instrument.label),
      error: (_, _) => ('JOTCOIN · OFFLINE', Instrument.faint),
    );

    final reachable = statsAsync.when(
      data: (s) => s.reachable,
      loading: () => true,
      error: (_, _) => false,
    );
    final seenLive = ref.watch(mainnetSeenLiveProvider);
    final mainnetDown = wallet.network == SoqNetwork.mainnet && !reachable;
    final mainnetWaiting = mainnetDown && !seenLive;
    final mainnetReconnecting = mainnetDown && seenLive;

    final masked = ref.watch(hideBalancesProvider);
    final total = masked ? '••••••' : wallet.displayBalance.toStringAsFixed(2);

    return Scaffold(
      backgroundColor: Instrument.void0,
      body: SafeArea(
        child: _feed(wallet, [
          const SizedBox(height: 14),
          Row(
            children: [
              ClipOval(
                child: Image.asset(
                  'assets/images/jotcoin-logo.png',
                  width: 28,
                  height: 28,
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text('ι Wallet', style: Instrument.heading(size: 17)),
              ),
              const SizedBox(width: 90),
            ],
          ),
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Row(
              children: [
                Icon(Icons.circle, size: 6, color: statusColor),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    statusText,
                    style: Instrument.eyebrow(size: 10, color: statusColor),
                  ),
                ),
              ],
            ),
          ),
          if (mainnetWaiting)
            _quietLine(
              'Connecting to Mainnet. Your address is ready to receive.',
            )
          else if (mainnetReconnecting)
            _quietLine('Reconnecting to the network.'),
          const SizedBox(height: 18),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF38241A), Instrument.void2],
              ),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Instrument.lineHi),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 6),
              child: Column(
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _toggleMask,
                    child: InstrumentReadout(
                      label: 'Balance',
                      value: total,
                      unit: wallet.network.ticker,
                      labelAction: InstrumentEye(
                        hidden: masked,
                        onTap: _toggleMask,
                      ),
                    ),
                  ),
                  _fiatLine(wallet.displayBalance),
                  if (wallet.hasPendingTx && !masked) ...[
                    const SizedBox(height: 10),
                    _pendingLine(wallet),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          _primaryActions(),
          const SizedBox(height: 20),
        ]),
      ),
    );
  }

  Widget _loading() => const Scaffold(
    backgroundColor: Instrument.void0,
    body: Center(
      child: SizedBox(
        width: 22,
        height: 22,
        child: CircularProgressIndicator(
          strokeWidth: 1.5,
          color: Instrument.signalDim,
        ),
      ),
    ),
  );

  // The one line that explains a Mainnet OFFLINE; the Send screen and the
  // Field Manual say the same. Aligned with the status text (dot + gap).
  Widget _quietLine(String text) => Padding(
    padding: const EdgeInsets.only(left: 14, right: 0, top: 4),
    child: Text(
      text,
      maxLines: 2,
      style: const TextStyle(
        color: Instrument.faint,
        fontSize: 10.5,
        height: 1.2,
      ),
    ),
  );

  /// The holdings line in money, under the ι readout.
  ///
  /// On Mainnet with the line switched on, the slot is reserved whether or not
  /// a rate has landed yet, so the first answer arriving a second after the
  /// balance does not shove the buttons and the feed
  /// down the screen. Otherwise it takes no space at all.
  Widget _fiatLine(double soq) {
    // livePriceProvider owns the opt-in and network rules; this only decides
    // whether to reserve the slot, which is wasted space when it can never
    // be filled.
    final network = ref.watch(walletProvider.select((w) => w.network));
    final show = ref.watch(displayPrefsProvider.select((p) => p.showFiat));
    if (network != SoqNetwork.mainnet || !show) return const SizedBox.shrink();

    final price = ref.watch(livePriceProvider);
    final currency = ref.watch(fiatCurrencyProvider);
    final masked = ref.watch(hideBalancesProvider);
    final value = price?.valueOf(soq);

    return SizedBox(
      // Two lines: the figure, and the source at no less than
      // kMinAttributionSize.
      height: 36,
      child: Center(
        child: value == null
            ? const SizedBox.shrink()
            : InstrumentFiat(
                value: masked
                    ? maskedMoney(currency)
                    : fmtMoney(value, currency),
                source: price?.attribution,
                age: price?.ageAt(DateTime.now()),
              ),
      ),
    );
  }

  Widget _pendingLine(WalletState wallet) {
    final sign = wallet.pendingBalance > 0 ? '+' : '';
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        SizedBox(
          width: 9,
          height: 9,
          child: CircularProgressIndicator(
            strokeWidth: 1.3,
            color: Instrument.signal.withValues(alpha: 0.7),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          '$sign${wallet.pendingBalance.toStringAsFixed(2)} SETTLING',
          style: TextStyle(
            color: Instrument.signal.withValues(alpha: 0.85),
            fontSize: 10.5,
            fontFamily: kMono,
            letterSpacing: 1.8,
          ),
        ),
      ],
    );
  }

  // ── two primary verbs ──
  Widget _primaryActions() => Row(
    children: [
      Expanded(
        child: InstrumentButton(
          label: 'Send',
          icon: Icons.north_east_rounded,
          primary: true,
          onTap: () => context.go('/send'),
        ),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: InstrumentButton(
          label: 'Receive',
          icon: Icons.south_west_rounded,
          primary: false,
          onTap: () => context.push('/receive'),
        ),
      ),
    ],
  );

  // ── the scrolling feed: the asset, the address, the backup nudge ──
  Widget _feed(WalletState wallet, List<Widget> header) {
    final masked = ref.watch(hideBalancesProvider);
    String n(double v, int dp) => masked ? maskedAmount : v.toStringAsFixed(dp);

    // The asset row's money sub-line follows the same rule as the hero's:
    // switched on only, mainnet only, fresh rate only, and masked with the
    // figure it sits under.
    final currency = ref.watch(fiatCurrencyProvider);
    final value = ref.watch(livePriceProvider)?.valueOf(wallet.displayBalance);
    final assetFiat = value == null
        ? null
        : (masked ? maskedMoney(currency) : fmtMoney(value, currency));

    return RefreshIndicator(
      onRefresh: _refresh,
      color: Instrument.signal,
      backgroundColor: Instrument.void2,
      child: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 22),
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        children: [
          ...header,
          if (wallet.mainnetSwitchNotice &&
              wallet.network == SoqNetwork.mainnet)
            _MainnetSwitchNotice(
              onDismiss: () => ref
                  .read(walletProvider.notifier)
                  .dismissMainnetSwitchNotice(),
            ),
          const InstrumentDivider(),
          const SizedBox(height: 12),
          Text('ASSETS', style: Instrument.eyebrow(size: 10)),
          const SizedBox(height: 8),
          _AssetRow(
            name: wallet.network.ticker,
            balance: n(wallet.displayBalance, 2),
            subValue: assetFiat,
            onTap: () => context.go('/send'),
          ),
          const SizedBox(height: 18),
          if (wallet.address.isNotEmpty) _addressRow(wallet.address),
          if (wallet.hasWallet && !wallet.backupConfirmed) ...[
            const SizedBox(height: 12),
            _backupNudge(),
          ],
          const SizedBox(height: 18),
          const InstrumentDivider(),
          const SizedBox(height: 12),
          Text('NETWORK', style: Instrument.eyebrow(size: 10)),
          const SizedBox(height: 4),
          _networkRow(),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  /// The weather in one line: the height and the network hashrate from the
  /// app's chain poll, opening the Network screen.
  Widget _networkRow() {
    // Three states, as the status line: loading, live, not answering.
    final (text, live) = ref
        .watch(chainWeatherProvider)
        .when(
          data: (c) => c.reachable
              ? ('BLOCK ${fmtInt(c.height)} · ${fmtHashrate(c.hashrate)}', true)
              : ('OFFLINE', false),
          loading: () => ('SYNCING', false),
          error: (_, _) => ('OFFLINE', false),
        );
    return GestureDetector(
      onTap: () => context.go('/network'),
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(
          children: [
            Icon(
              Icons.sensors,
              size: 14,
              color: live ? Instrument.signal : Instrument.faint,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                text,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: live ? Instrument.readout : Instrument.faint,
                  fontSize: 12.5,
                  fontFamily: kMono,
                  letterSpacing: 0.3,
                ),
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              size: 16,
              color: Instrument.faint,
            ),
          ],
        ),
      ),
    );
  }

  Widget _addressRow(String address) {
    final short =
        '${address.substring(0, 10)}…${address.substring(address.length - 6)}';
    return GestureDetector(
      onTap: () {
        Clipboard.setData(ClipboardData(text: address));
        HapticFeedback.selectionClick();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Address copied', style: TextStyle(fontSize: 12)),
            backgroundColor: Instrument.void2,
            behavior: SnackBarBehavior.floating,
            duration: Duration(seconds: 2),
          ),
        );
      },
      child: Row(
        children: [
          Icon(Icons.vpn_key_outlined, size: 13, color: Instrument.faint),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              short,
              style: TextStyle(
                color: Instrument.label,
                fontSize: 12.5,
                fontFamily: kMono,
                letterSpacing: 0.3,
              ),
            ),
          ),
          Icon(Icons.copy_outlined, size: 13, color: Instrument.faint),
        ],
      ),
    );
  }

  Widget _backupNudge() => GestureDetector(
    onTap: () => context.push('/seed-backup'),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.zero,
        color: Instrument.signal.withValues(alpha: 0.06),
        border: Border.all(
          color: Instrument.signal.withValues(alpha: 0.28),
          width: 1,
        ),
      ),
      child: Row(
        children: [
          Icon(Icons.priority_high_rounded, size: 15, color: Instrument.signal),
          const SizedBox(width: 10),
          Text(
            'BACK UP YOUR RECOVERY PHRASE',
            style: Instrument.eyebrow(size: 11),
          ),
          const Spacer(),
          Icon(Icons.chevron_right_rounded, size: 16, color: Instrument.signal),
        ],
      ),
    ),
  );
}

// ── austere asset row ──
class _AssetRow extends StatelessWidget {
  final String name;
  final String balance;

  /// The same holding in money, under the ι figure. Null whenever there is
  /// no figure to show — the row then reads exactly as before.
  final String? subValue;
  final VoidCallback? onTap;
  const _AssetRow({
    required this.name,
    required this.balance,
    this.subValue,
    this.onTap,
  });
  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    behavior: HitTestBehavior.opaque,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        children: [
          ClipOval(
            child: Image.asset(
              'assets/images/jotcoin-logo.png',
              width: 20,
              height: 20,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            name,
            style: const TextStyle(
              color: Instrument.readout,
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  balance,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Instrument.readout,
                    fontSize: 14,
                    fontFamily: kMono,
                  ),
                ),
                if (subValue != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subValue!,
                    style: const TextStyle(
                      color: Instrument.faint,
                      fontSize: 11,
                      fontFamily: kMono,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (onTap != null) ...[
            const SizedBox(width: 6),
            Icon(
              Icons.chevron_right_rounded,
              size: 16,
              color: Instrument.faint,
            ),
          ],
        ],
      ),
    ),
  );
}
