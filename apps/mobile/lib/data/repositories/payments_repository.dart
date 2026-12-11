import 'package:globalpay/data/api/api_client.dart';
import 'package:globalpay/data/api/generated/export.dart' as dto;
import 'package:globalpay/domain/models/money.dart';
import 'package:globalpay/domain/models/payment.dart';
import 'package:globalpay/domain/models/quote.dart';

const usdcDecimals = 6;

/// How the wallet's token is named unless the build says otherwise (AppConfig.tokenSymbol).
const defaultTokenSymbol = 'USDC';

/// Quote -> sign -> submit -> poll (POST /quotes, POST /payments, GET /payments/:id).
class PaymentsRepository {
  const PaymentsRepository({required this.api, this.tokenSymbol = defaultTokenSymbol});

  final ApiClient api;

  /// How amounts name the token: AppConfig.tokenSymbol.
  final String tokenSymbol;

  /// [fiatAmountMinor] (THB satang) is required when the QR has no amount.
  Future<Quote> requestQuote({required String payer, required String qrPayload, BigInt? fiatAmountMinor}) async {
    final response = await ApiClient.call(
      () => api.api.quotes.createQuote(
        body: dto.QuoteRequest(payer: payer, qrPayload: qrPayload, fiatAmountMinor: fiatAmountMinor?.toString()),
      ),
    );
    return quoteFromDto(response, symbol: tokenSymbol);
  }

  /// Sends the wallet's signature over [Quote.authorization], with its validity window, for the backend to
  /// relay. The payment starts as SUBMITTED.
  Future<Payment> submit(Quote quote, String signature) async {
    final authorization = quote.authorization;
    final body = dto.PaymentRequest(
      quoteId: quote.quoteId,
      validAfter: authorization.validAfter,
      validBefore: authorization.validBefore,
      signature: signature,
    );
    return paymentFromDto(await ApiClient.call(() => api.api.payments.submitPayment(body: body)), symbol: tokenSymbol);
  }

  Future<Payment> get(String paymentId) async =>
      paymentFromDto(await ApiClient.call(() => api.api.payments.getPayment(id: paymentId)), symbol: tokenSymbol);
}

/// [units] of the wallet's token, named [symbol] (USDC unless the build says otherwise, e.g. tUSD8 on Aevum).
TokenAmount usdc(String units, {String symbol = defaultTokenSymbol}) =>
    TokenAmount(symbol: symbol, units: BigInt.parse(units), decimals: usdcDecimals);

FiatAmount thb(String minor) => FiatAmount(currency: FiatCurrency.thb, minor: BigInt.parse(minor));

/// [minor] units of the currency with ISO code [code] (THB or INR).
FiatAmount fiat(String code, String minor) =>
    FiatAmount(currency: FiatCurrency.fromCode(code), minor: BigInt.parse(minor));

/// What the history calls a merchant without a name: a UPI ID (payments in India) or a PromptPay ID.
String merchantFallbackName(String kind, String targetId) => kind == 'upi' ? targetId : 'PromptPay $targetId';

/// A quote's currency: INR for a UPI QR, THB for PromptPay (also for a currency this build doesn't know, which
/// the merchant name then makes plain).
FiatAmount _quoteFiat(dto.OnChainQuote quote) => fiat(quote.fiatCurrency.json ?? 'THB', quote.fiatAmount);

Quote quoteFromDto(dto.QuoteResponse response, {String symbol = defaultTokenSymbol}) {
  final typed = response.authorizationToSign;
  return Quote(
    quoteId: response.quote.quoteId,
    payer: response.quote.payer,
    token: response.quote.token,
    tokenAmount: usdc(response.quote.tokenAmount, symbol: symbol),
    feeAmount: usdc(response.pricing.feeTokenAmount, symbol: symbol),
    fiatAmount: _quoteFiat(response.quote),
    rateE8: BigInt.parse(response.pricing.rateE8),
    spreadBps: response.pricing.spreadBps,
    merchant: QuoteMerchant(
      isMerchant: response.merchant.kind == dto.QuoteMerchantKind.merchant,
      isUpi: response.merchant.targetType == dto.QuoteMerchantTargetType.vpa,
      targetId: response.merchant.targetId,
      name: response.merchant.merchantName,
      city: response.merchant.merchantCity,
      reference: response.merchant.reference1,
    ),
    expiresAt: response.expiresAt,
    authorization: AuthorizationToSign(
      // The exact eth_signTypedData_v4 payload the backend checks the signature against.
      typedData: {
        'types': {
          for (final entry in typed.types.entries)
            entry.key: [
              for (final field in entry.value) {'name': field.name, 'type': field.type},
            ],
        },
        // Null for a type this app doesn't know, which the signing check refuses.
        'primaryType': typed.primaryType.json,
        'domain': typed.domain.toJson(),
        'message': typed.message.toJson(),
      },
      validAfter: typed.message.validAfter,
      validBefore: typed.message.validBefore,
    ),
  );
}

Payment paymentFromDto(dto.Payment response, {String symbol = defaultTokenSymbol}) {
  TxLink? link(dto.TxLink? tx) => tx == null ? null : TxLink(hash: tx.hash, url: tx.url);
  return Payment(
    id: response.id,
    quoteId: response.quoteId,
    status: PaymentStatus.fromApi(response.status.toJson()),
    fiatAmount: fiat(response.fiatCurrency, response.fiatAmount),
    tokenAmount: usdc(response.tokenAmount, symbol: symbol),
    merchantName: response.merchant.name ?? merchantFallbackName(response.merchant.kind, response.merchant.targetId),
    merchantId: response.merchant.targetId,
    createdAt: response.createdAt,
    failureReason: response.failureReason,
    payTx: link(response.transactions.pay),
    settleTx: link(response.transactions.settle),
    refundTx: link(response.transactions.refund),
    payout: switch (response.payout) {
      null => null,
      final payout => Payout(
        status: PayoutStatus.fromApi(payout.status.json),
        provider: payout.provider,
        reference: payout.reference,
      ),
    },
  );
}
