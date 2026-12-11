import 'package:flutter_test/flutter_test.dart';
import 'package:globalpay/core/config/app_config.dart';
import 'package:globalpay/core/storage/secure_store.dart';

import 'evm_test_app.dart';
import 'fake_backend.dart';
import 'scripted_backend.dart';
import 'spy_wallet.dart';

/// The Aevum testnet: chain 44005, where the wallet's token is tUSD8.
const aevum = AppConfig(
  apiBaseUrl: 'http://backend.test',
  chainId: 44005,
  settlementAddress: FakeBackend.settlement,
  tokenSymbol: 'tUSD8',
);

/// A local chain whose token is also called tUSD8: the symbol is a setting of its own, apart from the chain.
const localTusd8 = AppConfig(
  apiBaseUrl: 'http://backend.test',
  chainId: 31337,
  settlementAddress: FakeBackend.settlement,
  tokenSymbol: 'tUSD8',
);

/// Signs in with the dev wallet on [config] and waits for Home.
Future<ScriptedBackend> signedInOn(WidgetTester tester, AppConfig config, {FakeBackend? fake}) async {
  final backend = ScriptedBackend(fake ?? (FakeBackend()..kycStatus = 'APPROVED'));
  final store = MemorySecureStore();
  final wallet = SpyWallet(store: store, importKey: testKey);
  await startApp(tester, evmTestApp(backend, store, wallet, config: config));
  await pumpUntilFound(tester, find.text(signInButton));
  await tapText(tester, signInButton);
  await pumpUntilFound(tester, find.text('Scan & pay'));
  return backend;
}
