import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:globalpay/core/storage/secure_store.dart';
import 'package:globalpay/services/wallet/local_key_signer.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../support/evm_test_app.dart';
import '../support/fake_backend.dart';
import '../support/scripted_backend.dart';
import '../support/spy_wallet.dart';
import '../support/token_configs.dart';

/// The wallet's token is named from the config (TOKEN_SYMBOL): tUSD8 on Aevum, USDC when nothing says otherwise.
void main() {
  group('login', () {
    testWidgets('names the wallet token from the config: tUSD8 on Aevum', (tester) async {
      final store = MemorySecureStore();
      await startApp(tester, evmTestApp(ScriptedBackend(FakeBackend()), store, SpyWallet(store: store), config: aevum));
      await pumpUntilFound(tester, find.text(signInButton));
      expect(find.text('Pay any\nshop QR\nwith tUSD8.'), findsOneWidget);
      expect(find.textContaining('USDC'), findsNothing);
    });

    testWidgets('says USDC when the config names no other token', (tester) async {
      final store = MemorySecureStore();
      await startApp(tester, evmTestApp(ScriptedBackend(FakeBackend()), store, SpyWallet(store: store)));
      await pumpUntilFound(tester, find.text(signInButton));
      expect(find.text('Pay any\nshop QR\nwith USDC.'), findsOneWidget);
    });
  });

  group('Home, Receive and Request on Aevum (chain 44005)', () {
    testWidgets('Home tags the balance tUSD8', (tester) async {
      await signedInOn(tester, aevum);
      await pumpUntilFound(tester, find.byKey(const Key('balance')));
      expect(find.text('tUSD8'), findsOneWidget);
      expect(find.text('USDC'), findsNothing);
      // Screen readers hear the exact amount in the token's name.
      expect(tester.widget<Text>(find.byKey(const Key('balance'))).semanticsLabel, '10000.000000 tUSD8');
    });

    testWidgets('Receive names tUSD8 and this chain', (tester) async {
      await signedInOn(tester, aevum);
      await tapText(tester, 'Receive');
      await pumpUntilFound(tester, find.byType(QrImageView));
      expect(find.text('Receive tUSD8'), findsOneWidget);
      expect(find.textContaining('Send tUSD8 on chain 44005'), findsOneWidget);
      expect(find.text(LocalKeySigner(testKey).address), findsOneWidget);
    });

    testWidgets('Request asks for an amount in tUSD8', (tester) async {
      await signedInOn(tester, aevum);
      await tapText(tester, 'Request');
      await pumpUntilFound(tester, find.byKey(const Key('request-amount')));
      expect(
        find.descendant(of: find.byKey(const Key('request-amount')), matching: find.text('tUSD8')),
        findsOneWidget,
        reason: 'the amount field suffix',
      );
      await tapText(tester, 'Request');
      await tester.pump();
      expect(find.text('Enter an amount in tUSD8'), findsOneWidget);
    });
  });

  group('Home on a local chain (31337)', () {
    testWidgets('tags the balance USDC unless the config says otherwise', (tester) async {
      await signedInOn(tester, evmTestConfig);
      expect(find.text('USDC'), findsOneWidget);
      expect(find.text('tUSD8'), findsNothing);
    });
  });

  group('paying with tUSD8', () {
    testWidgets('the quote, the confirm button and the signing note name tUSD8', (tester) async {
      await signedInOn(tester, localTusd8);
      await scanQr(tester, promptPay250, find.text('Pay 7.477454 tUSD8'));
      expect(find.text('33.77 THB/tUSD8'), findsOneWidget, reason: 'the rate');
      expect(find.text('0.074034 tUSD8'), findsOneWidget, reason: 'the fee');
      expect(find.textContaining('sign a tUSD8 authorisation'), findsOneWidget);
      expect(find.textContaining('USDC'), findsNothing);
    });

    testWidgets('a UPI quote shows its rate per tUSD8', (tester) async {
      await signedInOn(tester, localTusd8);
      await scanQr(tester, upiDynamic, find.text('Pay 2.994012 tUSD8'));
      expect(find.text('84.33 INR/tUSD8'), findsOneWidget);
    });

    testWidgets('the status screen, the steps and the history tile name tUSD8', (tester) async {
      await signedInOn(tester, localTusd8);
      await scanQr(tester, promptPay250, find.text('Pay 7.477454 tUSD8'));
      await tapText(tester, 'Pay 7.477454 tUSD8');
      await pumpUntilFound(tester, find.text('Payment status'));
      await pumpUntilFound(tester, find.text('The merchant received ฿250.00.'), maxFrames: 50);
      expect(find.text('7.477454 tUSD8'), findsOneWidget, reason: 'You paid');
      expect(find.text('tUSD8 received on-chain'), findsOneWidget);
      expect(find.textContaining('USDC'), findsNothing);

      await tapText(tester, 'Done');
      await pumpUntilFound(tester, find.text('GLOBALPAY TEST CAFE'));
      expect(find.textContaining(' · 7.477454 tUSD8'), findsOneWidget, reason: 'the history tile');
    });

    testWidgets('a refund says the tUSD8 was returned', (tester) async {
      await signedInOn(tester, localTusd8, fake: FakeBackend(finalStatus: 'REFUNDED')..kycStatus = 'APPROVED');
      await openStatus(tester);
      await pumpUntilFound(tester, find.text('The merchant payout failed, so your tUSD8 was returned.'), maxFrames: 50);
      expect(find.text('tUSD8 refunded'), findsOneWidget);
      expect(find.textContaining('USDC'), findsNothing);
    });
  });
}
