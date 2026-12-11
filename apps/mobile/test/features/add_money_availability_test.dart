import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:globalpay/app/router.dart';

import '../support/evm_test_app.dart';
import '../support/token_configs.dart';

/// Add money (the card on-ramp) is offered everywhere except Aevum, chain 44005, where it cannot deliver tokens.
void main() {
  const addMoneyActions = ['Request', 'Pay by tap', 'Add money', 'Receive', 'Card key'];
  const withoutAddMoney = ['Request', 'Pay by tap', 'Receive', 'Card key'];

  group('Aevum (chain 44005)', () {
    testWidgets('Home has no Add money, and keeps the other four quick actions', (tester) async {
      await signedInOn(tester, aevum);
      expect(find.text('Add money'), findsNothing);
      for (final action in withoutAddMoney) {
        expect(find.text(action), findsOneWidget, reason: action);
      }
    });

    testWidgets('the four quick actions fill the row and fit a narrow phone', (tester) async {
      await signedInOn(tester, aevum);
      tester.view.physicalSize = const Size(960, 2400);
      tester.view.devicePixelRatio = 3;
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
      final centres = [for (final action in withoutAddMoney) tester.getCenter(find.text(action)).dx];
      expect(centres, [...centres]..sort(), reason: 'in order, left to right');
      // A 320 dp wide phone: each action has a quarter of the row, so the last one sits at its right end.
      expect(centres.last, greaterThan(320 * 0.75));
    });

    testWidgets('opening the Add money route says it is unavailable and starts no order', (tester) async {
      final backend = await signedInOn(tester, aevum);
      unawaited(GoRouter.of(tester.element(find.text('Scan & pay'))).push(Routes.addMoney));
      await pumpUntilFound(tester, find.byKey(const Key('add-money-unavailable')));
      expect(find.textContaining("Add money isn't available on this network"), findsOneWidget);
      expect(find.textContaining('Send tUSD8 to your wallet address'), findsOneWidget);
      expect(find.byKey(const Key('add-money-amount')), findsNothing);
      expect(find.text('Continue to payment'), findsNothing);
      await tester.pump(const Duration(seconds: 1));
      expect(backend.count('POST', '/onramp/orders'), 0);
    });
  });

  group('a local chain (31337)', () {
    testWidgets('Home has Add money, with five quick actions', (tester) async {
      await signedInOn(tester, evmTestConfig);
      for (final action in addMoneyActions) {
        expect(find.text(action), findsOneWidget, reason: action);
      }
    });

    testWidgets('the Add money route opens its form', (tester) async {
      final backend = await signedInOn(tester, evmTestConfig);
      await tapText(tester, 'Add money');
      await pumpUntilFound(tester, find.byKey(const Key('add-money-amount')));
      expect(find.byKey(const Key('add-money-unavailable')), findsNothing);
      expect(find.text('Buy USDC with baht. It goes straight to your wallet.'), findsOneWidget);
      expect(backend.count('POST', '/onramp/orders'), 0);
    });

    testWidgets('a token named tUSD8 still gets Add money: only chain 44005 hides it', (tester) async {
      await signedInOn(tester, localTusd8);
      expect(find.text('tUSD8'), findsOneWidget);
      expect(find.text('Add money'), findsOneWidget);
    });
  });
}
