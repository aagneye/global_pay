import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:globalpay/app/router.dart';
import 'package:globalpay/core/errors/app_exception.dart';
import 'package:globalpay/core/providers.dart';
import 'package:globalpay/core/widgets/common.dart';
import 'package:globalpay/app/theme.dart';
import 'package:globalpay/domain/models/payment_qr.dart';
import 'package:globalpay/domain/models/quote.dart';
import 'package:globalpay/domain/models/upi_qr.dart';
import 'package:globalpay/domain/signing/authorization_check.dart';

import 'package:globalpay/features/auth/session_controller.dart';
import 'package:globalpay/features/card_key/card_widgets.dart';

final _amount = RegExp(r'^\d+(\.\d{1,2})?$');

/// A card tapped to approve a payment that isn't the registered card key.
const cardKeyMismatch = AppException(
  'card_key_mismatch',
  "That's not your registered card. Nothing was signed.",
);

/// Parses "250", "250.5" or "250.50" baht into satang (or rupees into paise: both have 2 decimals).
/// Null if invalid or not positive.
BigInt? parseThb(String text) {
  final value = text.trim();
  if (!_amount.hasMatch(value)) return null;
  final [whole, fraction] = [...value.split('.'), ''].take(2).toList();
  final minor = BigInt.parse(whole + fraction.padRight(2, '0'));
  return minor > BigInt.zero ? minor : null;
}

/// Shows the merchant and a 60-second quote, then signs the USDC authorisation and submits it.
class ConfirmScreen extends ConsumerStatefulWidget {
  const ConfirmScreen({super.key, required this.qr});

  /// A PromptPay or UPI QR.
  final PaymentQr qr;

  @override
  ConsumerState<ConfirmScreen> createState() => _ConfirmScreenState();
}

class _ConfirmScreenState extends ConsumerState<ConfirmScreen> {
  final _amountText = TextEditingController();
  Quote? _quote;
  Object? _error;
  bool _busy = false;
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    // A dynamic QR fixes the amount, so quote straight away.
    if (widget.qr.amount != null) WidgetsBinding.instance.addPostFrameCallback((_) => _requestQuote());
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_quote != null && mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _amountText.dispose();
    super.dispose();
  }

  Future<void> _guarded(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on Object catch (error) {
      if (mounted && !cancelledByUser(error)) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _requestQuote() => _guarded(() async {
    BigInt? minor;
    if (widget.qr.amount == null) {
      minor = parseThb(_amountText.text);
      if (minor == null) throw FormatException('Enter an amount in ${widget.qr.currency.name}, e.g. 120 or 59.50');
    }
    final payer = ref.read(sessionProvider).value!.walletAddress;
    final quote = await ref
        .read(paymentsRepositoryProvider)
        .requestQuote(payer: payer, qrPayload: widget.qr.raw, fiatAmountMinor: minor);
    setState(() => _quote = quote);
  });

  Future<void> _pay(Quote quote) => _guarded(() async {
    // With a card key, the registered card must tap first: before the fingerprint and before anything is signed.
    if (!await _approveWithCard()) return;
    // Never sign more, to anyone else or on another chain than this screen shows, whatever the backend sent.
    final config = ref.read(appConfigProvider);
    checkQuoteAuthorization(
      quote,
      wallet: ref.read(sessionProvider).value!.walletAddress,
      chainId: config.chainId,
      settlement: config.settlementAddress,
      now: DateTime.now(),
    );
    final signature = await ref.read(walletServiceProvider).signTypedData(quote.authorization.typedData);
    final payment = await ref.read(paymentsRepositoryProvider).submit(quote, signature);
    if (mounted) context.pushReplacement(Routes.status(payment.id));
  });

  /// True to go on: there's no card key, or the registered card was tapped. False if the user cancelled.
  /// Throws [cardKeyMismatch] for another card.
  Future<bool> _approveWithCard() async {
    final store = ref.read(cardKeyStoreProvider);
    final key = await store.current();
    if (key == null) return true;
    if (!mounted) return false;
    final card = await showCardTapSheet(
      context,
      title: 'Tap your card to approve',
      detail: 'Card •••• ${key.last4} on the back of your phone, then your fingerprint.',
      demoLabel: 'Tap demo card',
    );
    if (card == null) return false;
    if (!await store.matches(card)) throw cardKeyMismatch;
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final qr = widget.qr;
    final quote = _quote;
    final left = quote?.timeLeft(DateTime.now()) ?? Duration.zero;
    final expired = quote != null && left == Duration.zero;
    final bigAmount = theme.textTheme.displayMedium?.copyWith(
      fontWeight: FontWeight.w500,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Confirm payment')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              leading: Icon(qr.isMerchant ? Icons.storefront : Icons.person),
              title: Text(qr.payeeName),
              subtitle: Text(qr.payeeDetail),
              trailing: qr is UpiQr ? const AccentTag('UPI') : null,
            ),
          ),
          const SizedBox(height: 16),
          if (qr.amount != null)
            Text(qr.amount!.format(), style: theme.textTheme.displaySmall, textAlign: TextAlign.center)
          else
            // A static QR: the payer types the amount, in the payee's currency.
            TextField(
              key: const Key('amount'),
              controller: _amountText,
              enabled: quote == null && !_busy,
              autofocus: true,
              textAlign: TextAlign.center,
              style: bigAmount,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                hintText: '0',
                prefixText: qr.currency.symbol,
                prefixStyle: bigAmount?.copyWith(color: Brand.muted),
                helperText: 'Amount in ${qr.currency.name}',
              ),
              onSubmitted: (_) => _requestQuote(),
            ),
          const SizedBox(height: 16),
          if (quote != null) ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    DetailRow('You pay', quote.tokenAmount.format(), emphasis: true),
                    DetailRow('Merchant gets', quote.fiatAmount.format()),
                    DetailRow('Rate', quote.formatRate()),
                    DetailRow('Fee (${quote.spreadBps / 100}%)', quote.feeAmount.format()),
                    const Divider(),
                    DetailRow(
                      'Quote valid for',
                      expired ? 'Expired' : '${left.inMinutes}:${(left.inSeconds % 60).toString().padLeft(2, '0')}',
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
          if (_error != null) ErrorView(error: _error!),
          const SizedBox(height: 8),
          if (quote == null || expired)
            FilledButton(
              onPressed: _busy || (qr.amount != null && quote == null && _error == null) ? null : _requestQuote,
              child: _busy
                  ? const _Spinner()
                  : Text(
                      expired
                          ? 'Get a new quote'
                          : qr.amount != null
                          ? 'Try again'
                          : 'Get quote',
                    ),
            )
          else
            FilledButton(
              onPressed: _busy ? null : () => _pay(quote),
              child: _busy ? const _Spinner() : Text('Pay ${quote.tokenAmount.format()}'),
            ),
          const SizedBox(height: 8),
          Text(
            'Paying asks your wallet to sign a ${ref.watch(appConfigProvider).tokenSymbol} authorisation '
            'for exactly this quote. No gas needed.',
            style: theme.textTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

class _Spinner extends StatelessWidget {
  const _Spinner();

  @override
  Widget build(BuildContext context) =>
      const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2));
}
