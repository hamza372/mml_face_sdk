library;

import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'mml_face_sdk_platform_interface.dart';
import 'src/license.dart';
import 'src/model_pack.dart';
import 'src/types.dart';

export 'package:cryptography/cryptography.dart'
    show SimplePublicKey, KeyPairType;
export 'src/license.dart';
export 'src/liveness_decision.dart';
export 'src/model_pack.dart' show ModelPackDescriptor;
export 'src/preprocessing.dart';
export 'src/types.dart';

/// Main entry point for activation, enrollment, recognition, and liveness.
class MmlFaceSdk {
  /// Creates an SDK client that verifies licences with [publicLicenseKey].
  ///
  /// [matchThreshold] is a compatibility default and should be calibrated on
  /// representative users, devices, and capture conditions before production.
  MmlFaceSdk({
    required this.publicLicenseKey,
    this.matchThreshold = 0.75,
    LicenseClock? clock,
  }) : _clock = clock ?? const SystemLicenseClock();

  /// Ed25519 public key used to verify signed offline licence tokens.
  final SimplePublicKey publicLicenseKey;

  /// Minimum cosine similarity used when computing [VerificationResult.matched].
  final double matchThreshold;
  final LicenseClock _clock;
  LicenseClaims? _license;

  /// Private model-pack format required by this SDK release.
  static const currentModelPackVersion = '1';

  /// Whether a valid licence has been initialized in this SDK instance.
  bool get isLicensed => _license != null;

  /// Returns the native app and installation identifiers used for licensing.
  Future<DeviceBinding> deviceBinding() async {
    final raw = await MmlFaceSdkPlatform.instance.getDeviceBinding();
    return DeviceBinding(
      appId: raw['appId']! as String,
      deviceId: raw['deviceId']! as String,
      platform: raw['platform']! as String,
    );
  }

  /// Verifies an existing offline [license] and confirms models are installed.
  Future<LicenseClaims> initialize({required String license}) async {
    final binding = await deviceBinding();
    final claims = await OfflineLicenseValidator(
      publicKey: publicLicenseKey,
      clock: _clock,
    ).validate(license, binding: binding);
    if (!await MmlFaceSdkPlatform.instance.hasModelPack(
      currentModelPackVersion,
    )) {
      throw const FaceSdkException(
        FaceSdkError.modelUnavailable,
        'The private model pack has not been installed.',
      );
    }
    _license = claims;
    return _license!;
  }

  /// Activates this installation and installs its encrypted private model pack.
  ///
  /// The returned licence token should be stored in platform secure storage and
  /// supplied to [initialize] on subsequent launches.
  Future<String> activate({
    required Uri endpoint,
    required String activationCode,
  }) async {
    final binding = await deviceBinding();
    final activation = await LicenseActivator().activate(
      endpoint: endpoint,
      activationCode: activationCode,
      binding: binding,
    );
    await OfflineLicenseValidator(
      publicKey: publicLicenseKey,
      clock: _clock,
    ).validate(activation.license, binding: binding);
    await ModelPackInstaller().downloadAndInstall(activation.modelPack);
    await initialize(license: activation.license);
    return activation.license;
  }

  /// Creates a local face template from one JPEG or PNG image.
  Future<FaceTemplate> createTemplate(Uint8List encodedImage) async {
    _requireLicense();
    final raw = await _native(
      () => MmlFaceSdkPlatform.instance.createTemplate(encodedImage),
    );
    return FaceTemplate.fromNative(raw);
  }

  /// Creates a local face template from an Android NV21 camera frame.
  Future<FaceTemplate> createTemplateFromFrame({
    required Uint8List nv21,
    required int width,
    required int height,
    required int rotationDegrees,
  }) async {
    _requireLicense();
    final raw = await _native(
      () => MmlFaceSdkPlatform.instance.createTemplateFrame(
        nv21,
        width,
        height,
        rotationDegrees,
      ),
    );
    return FaceTemplate.fromNative(raw);
  }

  /// Compares one encoded image with [template] without a liveness decision.
  Future<VerificationResult> recognize({
    required Uint8List encodedImage,
    required FaceTemplate template,
  }) => _compare(encodedImage, template, liveness: false);

  /// Adds an encoded frame to the recommended multi-frame liveness flow.
  Future<VerificationResult> verify({
    required Uint8List encodedImage,
    required FaceTemplate template,
  }) => _compare(encodedImage, template, liveness: true);

  /// Lower-assurance, single-capture passive-liveness and face comparison.
  ///
  /// Prefer [verify] with a short sequence of frames for security-sensitive
  /// use cases. Single-image thresholds must be calibrated independently.
  Future<VerificationResult> verifySingleImage({
    required Uint8List encodedImage,
    required FaceTemplate template,
  }) async {
    _requireLicense();
    _validateTemplate(template);
    final raw = await _native(
      () => MmlFaceSdkPlatform.instance.verifySingleImage(
        encodedImage,
        template.embedding,
      ),
    );
    return _result(raw, liveness: true);
  }

  /// Compares an Android NV21 frame with [template] without liveness.
  Future<VerificationResult> recognizeFrame({
    required Uint8List nv21,
    required int width,
    required int height,
    required int rotationDegrees,
    required FaceTemplate template,
  }) => _compareFrame(
    nv21,
    width,
    height,
    rotationDegrees,
    template,
    liveness: false,
  );

  /// Adds an Android NV21 frame to the recommended liveness flow.
  Future<VerificationResult> verifyFrame({
    required Uint8List nv21,
    required int width,
    required int height,
    required int rotationDegrees,
    required FaceTemplate template,
  }) => _compareFrame(
    nv21,
    width,
    height,
    rotationDegrees,
    template,
    liveness: true,
  );

  /// Lower-assurance single-frame variant of [verifySingleImage].
  Future<VerificationResult> verifySingleImageFrame({
    required Uint8List nv21,
    required int width,
    required int height,
    required int rotationDegrees,
    required FaceTemplate template,
  }) async {
    _requireLicense();
    _validateTemplate(template);
    final raw = await _native(
      () => MmlFaceSdkPlatform.instance.verifySingleImageFrame(
        nv21,
        width,
        height,
        rotationDegrees,
        template.embedding,
      ),
    );
    return _result(raw, liveness: true);
  }

  Future<VerificationResult> _compare(
    Uint8List image,
    FaceTemplate template, {
    required bool liveness,
  }) async {
    _requireLicense();
    _validateTemplate(template);
    final raw = await _native(
      () => MmlFaceSdkPlatform.instance.verify(
        image,
        template.embedding,
        liveness: liveness,
      ),
    );
    return _result(raw, liveness: liveness);
  }

  Future<VerificationResult> _compareFrame(
    Uint8List nv21,
    int width,
    int height,
    int rotationDegrees,
    FaceTemplate template, {
    required bool liveness,
  }) async {
    _requireLicense();
    _validateTemplate(template);
    final raw = await _native(
      () => MmlFaceSdkPlatform.instance.verifyFrame(
        nv21,
        width,
        height,
        rotationDegrees,
        template.embedding,
        liveness: liveness,
      ),
    );
    return _result(raw, liveness: liveness);
  }

  VerificationResult _result(
    Map<Object?, Object?> raw, {
    required bool liveness,
  }) {
    final similarity = (raw['similarity'] as num?)?.toDouble();
    return VerificationResult(
      matched:
          similarity != null &&
          similarity >= matchThreshold &&
          (!liveness || raw['livenessPassed'] == true),
      similarity: similarity,
      livenessRequired: liveness,
      livenessPassed: raw['livenessPassed'] as bool?,
      livenessReady: raw['livenessReady'] as bool? ?? false,
      livenessSampleCount: (raw['livenessSampleCount'] as num?)?.toInt() ?? 0,
      livenessScore: (raw['livenessScore'] as num?)?.toDouble(),
      spoofLatched: raw['spoofLatched'] as bool? ?? false,
      quality: FaceQuality.fromNative(raw),
    );
  }

  void _validateTemplate(FaceTemplate template) {
    if (template.embedding.isEmpty ||
        template.embedding.any((value) => !value.isFinite)) {
      throw const FaceSdkException(
        FaceSdkError.templateIncompatible,
        'Template contains invalid values.',
      );
    }
    if (template.modelId != FaceTemplate.currentModelId) {
      throw const FaceSdkException(
        FaceSdkError.templateIncompatible,
        'Template was created with an incompatible model.',
      );
    }
  }

  /// Clears accumulated liveness state before a new subject or camera session.
  Future<void> resetLiveness() => MmlFaceSdkPlatform.instance.resetLiveness();

  /// Releases native inference resources owned by this SDK instance.
  Future<void> dispose() => MmlFaceSdkPlatform.instance.dispose();

  void _requireLicense() {
    final license = _license;
    if (license == null ||
        (!license.isPerpetual && !_clock.now().isBefore(license.expiresAt!))) {
      throw const FaceSdkException(
        FaceSdkError.licenseInvalid,
        'A valid SDK licence is required.',
      );
    }
  }

  Future<Map<Object?, Object?>> _native(
    Future<Map<Object?, Object?>> Function() operation,
  ) async {
    try {
      return await operation();
    } catch (error) {
      final text = error.toString();
      final code = FaceSdkError.values.firstWhere(
        (value) => text.contains(value.name),
        orElse: () => FaceSdkError.internal,
      );
      throw FaceSdkException(code, 'Face operation failed.');
    }
  }
}
