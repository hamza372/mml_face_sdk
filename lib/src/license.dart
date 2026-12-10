import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:http/http.dart' as http;

import 'types.dart';
import 'model_pack.dart';

/// Native identifiers that bind a licence to an app installation.
class DeviceBinding {
  /// Creates an immutable device binding.
  const DeviceBinding({
    required this.appId,
    required this.deviceId,
    required this.platform,
  });

  /// Android package name or iOS bundle identifier.
  final String appId;

  /// Installation-specific identifier protected by the host platform.
  final String deviceId;

  /// Native platform name reported by the plugin.
  final String platform;

  /// Serializes this binding for an activation request.
  Map<String, String> toJson() => {
    'appId': appId,
    'deviceId': deviceId,
    'platform': platform,
  };
}

/// Verified claims contained in an offline licence token.
class LicenseClaims {
  /// Creates a set of verified licence claims.
  const LicenseClaims({
    required this.licenseId,
    required this.appId,
    required this.deviceId,
    required this.issuedAt,
    required this.isPerpetual,
    required this.expiresAt,
  });

  /// Unique licence identifier.
  final String licenseId;

  /// App identifier authorized by the licence.
  final String appId;

  /// Installation identifier authorized by the licence.
  final String deviceId;

  /// UTC issuance time.
  final DateTime issuedAt;

  /// Whether the licence has no expiry time.
  final bool isPerpetual;

  /// UTC expiry time for trials, otherwise `null`.
  final DateTime? expiresAt;
}

/// Time source used when validating licence validity periods.
abstract interface class LicenseClock {
  /// Returns the current time.
  DateTime now();
}

/// UTC system-clock implementation used by default.
class SystemLicenseClock implements LicenseClock {
  /// Creates a system clock.
  const SystemLicenseClock();
  @override
  DateTime now() => DateTime.now().toUtc();
}

/// Verifies signed, app-bound licence tokens without a network request.
class OfflineLicenseValidator {
  /// Creates a validator using the supplied Ed25519 [publicKey].
  OfflineLicenseValidator({required this.publicKey, LicenseClock? clock})
    : clock = clock ?? const SystemLicenseClock();

  /// Ed25519 key used to verify licence signatures.
  final SimplePublicKey publicKey;

  /// Time source used for trial validity checks.
  final LicenseClock clock;

  /// Validates [token] against the current app and installation [binding].
  Future<LicenseClaims> validate(
    String token, {
    required DeviceBinding binding,
  }) async {
    try {
      final parts = token.split('.');
      if (parts.length != 3) throw const FormatException();
      final signed = utf8.encode('${parts[0]}.${parts[1]}');
      final signature = Signature(_decode(parts[2]), publicKey: publicKey);
      if (!await Ed25519().verify(signed, signature: signature)) {
        throw const FormatException();
      }
      final header =
          jsonDecode(utf8.decode(_decode(parts[0]))) as Map<String, dynamic>;
      final body =
          jsonDecode(utf8.decode(_decode(parts[1]))) as Map<String, dynamic>;
      if (header['alg'] != 'EdDSA' || header['typ'] != 'MML-LIC') {
        throw const FormatException();
      }
      final isPerpetual = body['perpetual'] == true;
      final expiresAt = isPerpetual
          ? null
          : DateTime.fromMillisecondsSinceEpoch(
              (body['exp'] as int) * 1000,
              isUtc: true,
            );
      final claims = LicenseClaims(
        licenseId: body['jti'] as String,
        appId: body['appId'] as String,
        deviceId: body['deviceId'] as String,
        issuedAt: DateTime.fromMillisecondsSinceEpoch(
          (body['iat'] as int) * 1000,
          isUtc: true,
        ),
        isPerpetual: isPerpetual,
        expiresAt: expiresAt,
      );
      final now = clock.now().toUtc();
      if (claims.appId != binding.appId ||
          claims.deviceId != binding.deviceId ||
          claims.issuedAt.isAfter(now.add(const Duration(minutes: 5))) ||
          (!claims.isPerpetual &&
              (!now.isBefore(claims.expiresAt!) ||
                  claims.expiresAt!.difference(claims.issuedAt) >
                      const Duration(days: 7, minutes: 5)))) {
        throw const FormatException();
      }
      return claims;
    } catch (_) {
      throw const FaceSdkException(
        FaceSdkError.licenseInvalid,
        'Licence signature or device binding is invalid.',
      );
    }
  }

  static List<int> _decode(String value) =>
      base64Url.decode(base64Url.normalize(value));
}

/// Client for exchanging an activation code for a licence and model pack.
class LicenseActivator {
  /// Creates an activation client, optionally using a custom HTTP [client].
  LicenseActivator({http.Client? client}) : _client = client ?? http.Client();
  final http.Client _client;

  /// Activates [binding] through [endpoint] using [activationCode].
  Future<ActivationResponse> activate({
    required Uri endpoint,
    required String activationCode,
    required DeviceBinding binding,
  }) async {
    final response = await _client.post(
      endpoint,
      headers: {'content-type': 'application/json'},
      body: jsonEncode({'activationCode': activationCode, ...binding.toJson()}),
    );
    if (response.statusCode != 200) {
      throw const FaceSdkException(
        FaceSdkError.licenseInvalid,
        'Activation was rejected.',
      );
    }
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final token = body['license'] as String?;
    final pack = body['modelPack'] as Map<String, dynamic>?;
    if (token == null || pack == null) {
      throw const FaceSdkException(
        FaceSdkError.licenseInvalid,
        'Activation response was invalid.',
      );
    }
    try {
      return ActivationResponse(
        license: token,
        modelPack: ModelPackDescriptor.fromJson(pack),
      );
    } catch (_) {
      throw const FaceSdkException(
        FaceSdkError.licenseInvalid,
        'Activation response was invalid.',
      );
    }
  }
}

/// Successful activation payload returned by the licensing service.
class ActivationResponse {
  /// Creates an immutable activation response.
  const ActivationResponse({required this.license, required this.modelPack});

  /// Signed offline licence token.
  final String license;

  /// Encrypted private model-pack descriptor.
  final ModelPackDescriptor modelPack;
}
