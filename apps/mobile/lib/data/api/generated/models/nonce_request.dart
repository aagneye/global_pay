// coverage:ignore-file
// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, unused_import, invalid_annotation_target, unnecessary_import

import 'package:json_annotation/json_annotation.dart';

part 'nonce_request.g.dart';

@JsonSerializable()
class NonceRequest {
  const NonceRequest({
    required this.address,
  });
  
  factory NonceRequest.fromJson(Map<String, Object?> json) => _$NonceRequestFromJson(json);
  
  /// Wallet that will sign in (0x address)
  final String address;

  Map<String, Object?> toJson() => _$NonceRequestToJson(this);
}
