import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:globalpay/app/app.dart';
import 'package:globalpay/app/router.dart';
import 'package:globalpay/core/config/app_config.dart';
import 'package:globalpay/core/providers.dart';
import 'package:globalpay/core/storage/secure_store.dart';
import 'package:globalpay/data/api/api_client.dart';
import 'package:globalpay/features/auth/session_controller.dart';
import 'package:globalpay/features/scan/scan_screen.dart';
import 'package:globalpay/services/card_key/card_reader.dart';
import 'package:globalpay/services/push/push_service.dart';

import 'fake_backend.dart';
import 'fake_card_reader.dart';
import 'fake_tap.dart';
import 'scripted_backend.dart';
import 'spy_wallet.dart';

/// anvil account #4, a public test key: the dev wallet's key in these tests.
const testKey = '0x47e179ec197488593b187f80a00eb0da91f1b9d0b13f8733639f19c30a34926a';

/// The app on a local anvil chain, with the fake backend's settlement contract.
const evmTestConfig = AppConfig(
  apiBaseUrl: 'http://backend.test',
  chainId: 31337,
  settlementAddress: FakeBackend.settlement,
);

/// A dynamic PromptPay QR for 250.00 THB at GLOBALPAY TEST CAFE (from packages/fixtures).
const promptPay250 =
    '00020101021230600016A00000067701011201150999999999999010207INV00010306TABLE753037645406250.005802TH'
    '5919GLOBALPAY TEST CAFE6007BANGKOK6304E9FD';

const payPromptPay250 = 'Pay 7.477454 USDC';

/// A dynamic UPI merchant QR for ₹120.50 (the amount is fixed by the QR).
const upiDynamic = 'upi://pay?pa=chaipoint@okicici&pn=Chai%20Point&am=120.50&cu=INR&mc=5812&tr=CHAI43';

/// A static UPI merchant QR (no amount): Chai Point in Bengaluru.
const upiStatic = 'upi://pay?pa=chaipoint@okicici&pn=Chai%20Point&mc=5812&tr=CHAI42&cu=INR';

const signInButton = 'Continue with dev wallet';

/// The app over any backend [adapter], signing with the dev [wallet]: no NFC unless [cardReader] has it, no
/// vault, no push, no tap to pay. [onboarding] offers the card key step after the first sign-in.
/// [productionAuth]: a 401 from the backend expires the session, as in production.
Widget evmTestApp(
  HttpClientAdapter adapter,
  SecureStore store,
  SpyWallet wallet, {
  AppConfig config = evmTestConfig,
  CardReader? cardReader,
  bool onboarding = false,
  bool productionAuth = false,
}) => ProviderScope(
  overrides: [
    appConfigProvider.overrideWithValue(config),
    cardReaderProvider.overrideWithValue(cardReader ?? FakeCardReader()),
    cardKeyOnboardingProvider.overrideWithValue(onboarding),
    secureStoreProvider.overrideWithValue(store),
    walletServiceProvider.overrideWithValue(wallet),
    keyVaultProvider.overrideWithValue(null),
    apiClientProvider.overrideWith((ref) {
      final sessions = ref.watch(sessionStoreProvider);
      return ApiClient(
        config,
        token: () => sessions.current?.token,
        onUnauthorized: productionAuth ? () => ref.read(sessionProvider.notifier).expire() : null,
        dio: Dio()..httpClientAdapter = adapter,
      );
    }),
    cameraScannerProvider.overrideWithValue(false),
    tapCardProvider.overrideWithValue(FakeTapCard(supported: false)),
    tapReaderProvider.overrideWithValue(FakeTapReader()),
    pushServiceProvider.overrideWithValue(const NoPushService()),
  ],
  child: const GlobalPayApp(),
);

/// Pumps [app] on a phone-sized screen.
Future<void> startApp(WidgetTester tester, Widget app) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(app);
}

Future<void> pumpUntilFound(WidgetTester tester, Finder finder, {int maxFrames = 100}) async {
  for (var i = 0; i < maxFrames; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    if (finder.evaluate().isNotEmpty) return;
  }
  fail('Did not find $finder');
}

Future<void> tapText(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.text(label).last);
  await tester.tap(find.text(label).last);
  await tester.pump();
}

/// Signs in with the dev wallet (KYC approved) and waits for Home. [setUp] scripts the backend first.
Future<({ScriptedBackend backend, SpyWallet wallet})> signedInOnEvm(
  WidgetTester tester, {
  void Function(ScriptedBackend backend)? setUp,
}) async {
  final backend = ScriptedBackend(FakeBackend()..kycStatus = 'APPROVED');
  setUp?.call(backend);
  final store = MemorySecureStore();
  final wallet = SpyWallet(store: store, importKey: testKey);
  await startApp(tester, evmTestApp(backend, store, wallet));
  await pumpUntilFound(tester, find.text(signInButton));
  await tapText(tester, signInButton);
  await pumpUntilFound(tester, find.text('Scan & pay'));
  return (backend: backend, wallet: wallet);
}

/// From Home: scans [qr] (pasted) and waits for [until].
Future<void> scanQr(WidgetTester tester, String qr, Finder until) async {
  await tapText(tester, 'Scan & pay');
  await pumpUntilFound(tester, find.byKey(const Key('qr-text')));
  await tester.enterText(find.byKey(const Key('qr-text')), qr);
  await tapText(tester, 'Continue');
  await pumpUntilFound(tester, until);
}

/// From Home: scans [promptPay250] and waits for its quote's Pay button.
Future<void> quotePromptPay250(WidgetTester tester) => scanQr(tester, promptPay250, find.text(payPromptPay250));

/// Opens payment [paymentId]'s status screen from Home, as a history tile or a finished payment does.
Future<void> openStatus(WidgetTester tester, [String paymentId = FakeBackend.paymentId]) async {
  unawaited(GoRouter.of(tester.element(find.text('Scan & pay'))).push(Routes.status(paymentId)));
  await tester.pump();
}
