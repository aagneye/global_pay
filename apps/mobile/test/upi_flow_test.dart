import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:globalpay/features/history/history_screen.dart';
import 'package:globalpay/services/wallet/local_key_signer.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'support/evm_test_app.dart';
import 'support/fake_backend.dart';

/// Paying UPI QRs in rupees on the EVM wallet: scan, quote in INR, the wallet signs the EIP-3009
/// authorisation, the backend pays the merchant in rupees.
void main() {
  testWidgets('pays a static UPI QR in rupees: ₹ amount entry, quote, signed authorisation, merchant paid', (
    tester,
  ) async {
    final (:backend, :wallet) = await signedInOnEvm(tester);

    await tapText(tester, 'Scan & pay');
    await pumpUntilFound(tester, find.byKey(const Key('qr-text')));
    await tester.enterText(find.byKey(const Key('qr-text')), upiStatic);
    await tapText(tester, 'Continue');

    // The payee from the QR, and the amount asked for in rupees.
    await pumpUntilFound(tester, find.text('Chai Point'));
    expect(find.text('chaipoint@okicici · Ref CHAI42'), findsOneWidget);
    expect(find.text('UPI'), findsOneWidget);
    expect(find.text('₹'), findsOneWidget);
    expect(find.text('Amount in rupees'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('amount')), '250');
    await tapText(tester, 'Get quote');
    await pumpUntilFound(tester, find.text('Pay 2.994012 USDC'));
    final quoteRequest = backend.bodies('POST', '/quotes').single! as Map;
    expect(quoteRequest['qrPayload'], upiStatic);
    expect(quoteRequest['fiatAmountMinor'], '25000');
    expect(quoteRequest['payer'], matches(RegExp(r'^0x[0-9a-fA-F]{40}$')));
    expect(find.text('₹250.00'), findsOneWidget);
    expect(find.text('84.33 INR/USDC'), findsOneWidget);

    await tapText(tester, 'Pay 2.994012 USDC');
    await pumpUntilFound(tester, find.text('Payment status'));
    // The wallet signed the quote's USDC authorisation, and the backend got that signature back.
    final signed = wallet.signedTypedData.single;
    expect(signed['primaryType'], 'ReceiveWithAuthorization');
    final message = signed['message']! as Map;
    expect(message['to'], FakeBackend.settlement);
    final submitted = backend.bodies('POST', '/payments').single! as Map;
    expect(submitted['quoteId'], FakeBackend.quoteId);
    expect(submitted['validAfter'], message['validAfter']);
    expect(submitted['validBefore'], message['validBefore']);
    expect(submitted['signature'], matches(RegExp(r'^0x[0-9a-f]{130}$')));
    expect(submitted.keys, unorderedEquals(['quoteId', 'validAfter', 'validBefore', 'signature']));

    await pumpUntilFound(tester, find.text('The merchant received ₹250.00.'), maxFrames: 50);
    expect(find.text('UPI reference'), findsOneWidget);
    expect(find.text(FakeBackend.upiReference), findsOneWidget);
    expect(find.text('Paying the merchant in rupees'), findsOneWidget);
    await tapText(tester, 'Done');
    await pumpUntilFound(tester, find.byType(PaymentTile));
    expect(find.descendant(of: find.byType(PaymentTile), matching: find.text('₹250.00')), findsOneWidget);
    expect(find.descendant(of: find.byType(PaymentTile), matching: find.text('Chai Point')), findsOneWidget);
  });

  testWidgets('says what is wrong with a malformed UPI QR, without asking for a quote', (tester) async {
    final (:backend, wallet: _) = await signedInOnEvm(tester);
    await tapText(tester, 'Scan & pay');
    await pumpUntilFound(tester, find.byKey(const Key('qr-text')));
    await tester.enterText(find.byKey(const Key('qr-text')), 'upi://pay?pa=chaipoint@okicici&am=10&cu=USD');
    await tapText(tester, 'Continue');
    await pumpUntilFound(tester, find.textContaining('Only rupees (INR) are supported'));
    expect(backend.count('POST', '/quotes'), 0);
  });

  testWidgets('Home has five quick actions, including the card key, and they fit a narrow phone', (tester) async {
    await signedInOnEvm(tester);
    for (final action in ['Request', 'Pay by tap', 'Add money', 'Receive', 'Card key']) {
      expect(find.text(action), findsOneWidget, reason: action);
    }
    // The balance card's tag no longer names a network.
    expect(find.text('USDC'), findsOneWidget);

    // A 320 dp wide phone: five actions in a row without overflowing.
    tester.view.physicalSize = const Size(960, 2400);
    tester.view.devicePixelRatio = 3;
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
    for (final action in ['Request', 'Pay by tap', 'Add money', 'Receive', 'Card key']) {
      expect(find.text(action), findsOneWidget, reason: action);
    }
  });

  testWidgets('Receive shows the wallet address and a QR for this chain', (tester) async {
    await signedInOnEvm(tester);
    await tapText(tester, 'Receive');
    await pumpUntilFound(tester, find.byType(QrImageView));
    expect(find.textContaining('Send USDC on chain 31337'), findsOneWidget);
    expect(find.text(LocalKeySigner(testKey).address), findsOneWidget);
    expect(find.text('Copy address'), findsOneWidget);
  });
}
