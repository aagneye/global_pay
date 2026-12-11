import 'package:flutter_test/flutter_test.dart';
import 'package:globalpay/core/config/app_config.dart';

const testKey = '0x47e179ec197488593b187f80a00eb0da91f1b9d0b13f8733639f19c30a34926a';

Matcher refusesUrl(String url) => throwsA(
  isA<ArgumentError>().having((e) => e.name, 'name', 'API_BASE_URL').having((e) => e.invalidValue, 'value', url),
);

void main() {
  group('debug builds', () {
    test('accept a plain-http API and keep the dev wallet key', () {
      final config = AppConfig.checked(
        apiBaseUrl: 'http://10.0.2.2:3000',
        chainId: 31337,
        devWalletPrivateKey: testKey,
        release: false,
      );
      expect(config.apiBaseUrl, 'http://10.0.2.2:3000');
      expect(config.chainId, 31337);
      expect(config.devWalletPrivateKey, testKey);
    });

    test('treat an empty key as none', () {
      final config = AppConfig.checked(
        apiBaseUrl: 'http://10.0.2.2:3000',
        chainId: 1,
        devWalletPrivateKey: '',
        release: false,
      );
      expect(config.devWalletPrivateKey, isNull);
    });

    test('use the emulator and Aevum defaults when nothing is defined', () {
      final config = AppConfig.fromEnvironment(release: false);
      expect(config.apiBaseUrl, 'http://10.0.2.2:3000');
      expect(config.chainId, 44005);
      expect(config.tokenSymbol, 'USDC');
      expect(config.devWalletPrivateKey, isNull);
    });
  });

  group('release builds', () {
    test('accept an https API', () {
      final config = AppConfig.checked(apiBaseUrl: 'https://api.globalpay.example', chainId: 84532, release: true);
      expect(config.apiBaseUrl, 'https://api.globalpay.example');
    });

    test('refuse a plain-http or malformed API URL', () {
      for (final url in [
        'http://10.0.2.2:3000',
        'HTTP://api.globalpay.example',
        'api.globalpay.example',
        'https://',
        '',
      ]) {
        expect(() => AppConfig.checked(apiBaseUrl: url, chainId: 84532, release: true), refusesUrl(url), reason: url);
      }
    });

    test("refuse the emulator's default plain-http URL", () {
      expect(() => AppConfig.fromEnvironment(release: true), refusesUrl('http://10.0.2.2:3000'));
    });

    test('ignore the dev wallet key', () {
      final config = AppConfig.checked(
        apiBaseUrl: 'https://api.globalpay.example',
        chainId: 84532,
        devWalletPrivateKey: testKey,
        release: true,
      );
      expect(config.devWalletPrivateKey, isNull);
    });
  });

  group('test networks', () {
    test('Base Sepolia, a local anvil chain and Aevum are testnets; mainnets are not', () {
      for (final chainId in [84532, 31337, 44005]) {
        expect(
          AppConfig(apiBaseUrl: 'http://x', chainId: chainId).isTestnet,
          isTrue,
          reason: '$chainId',
        );
      }
      for (final chainId in [1, 8453]) {
        expect(
          AppConfig(apiBaseUrl: 'http://x', chainId: chainId).isTestnet,
          isFalse,
          reason: '$chainId',
        );
      }
    });

    test('the settlement address is optional: empty means unset', () {
      const settlement = '0xe7f1725E7734CE288F8367e1Bb143E90bb3F0512';
      final set = AppConfig.checked(
        apiBaseUrl: 'http://x',
        chainId: 31337,
        settlementAddress: settlement,
        release: false,
      );
      expect(set.settlementAddress, settlement);
      final empty = AppConfig.checked(apiBaseUrl: 'http://x', chainId: 31337, settlementAddress: '', release: false);
      expect(empty.settlementAddress, isNull);
      expect(AppConfig.fromEnvironment(release: false).settlementAddress, isNull);
    });
  });

  group('token symbol', () {
    test('is USDC unless the build names another', () {
      expect(const AppConfig(apiBaseUrl: 'http://x', chainId: 31337).tokenSymbol, 'USDC');
      expect(AppConfig.checked(apiBaseUrl: 'http://x', chainId: 31337, release: false).tokenSymbol, 'USDC');
      expect(AppConfig.fromEnvironment(release: false).tokenSymbol, 'USDC');
    });

    test('takes TOKEN_SYMBOL, e.g. tUSD8 on Aevum; an empty one means the default', () {
      expect(const AppConfig(apiBaseUrl: 'http://x', chainId: 44005, tokenSymbol: 'tUSD8').tokenSymbol, 'tUSD8');
      final aevum = AppConfig.checked(apiBaseUrl: 'http://x', chainId: 44005, tokenSymbol: 'tUSD8', release: false);
      expect(aevum.tokenSymbol, 'tUSD8');
      final empty = AppConfig.checked(apiBaseUrl: 'http://x', chainId: 44005, tokenSymbol: '', release: false);
      expect(empty.tokenSymbol, 'USDC');
    });

    test('is kept in release builds', () {
      final config = AppConfig.checked(
        apiBaseUrl: 'https://api.globalpay.example',
        chainId: 44005,
        tokenSymbol: 'tUSD8',
        release: true,
      );
      expect(config.tokenSymbol, 'tUSD8');
    });
  });

  group('Add money', () {
    test('is offered everywhere except Aevum, where the card on-ramp cannot deliver tokens', () {
      for (final chainId in [84532, 31337, 8453, 1]) {
        expect(AppConfig(apiBaseUrl: 'http://x', chainId: chainId).supportsAddMoney, isTrue, reason: '$chainId');
      }
      expect(const AppConfig(apiBaseUrl: 'http://x', chainId: 44005).supportsAddMoney, isFalse);
    });
  });

  test('isHttps', () {
    expect(AppConfig.isHttps('https://api.globalpay.example/v1'), isTrue);
    expect(AppConfig.isHttps('HTTPS://api.globalpay.example'), isTrue);
    expect(AppConfig.isHttps('http://api.globalpay.example'), isFalse);
    expect(AppConfig.isHttps('wss://api.globalpay.example'), isFalse);
    expect(AppConfig.isHttps('/relative'), isFalse);
  });
}
