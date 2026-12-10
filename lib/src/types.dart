/// Stable error categories returned by SDK operations.
enum FaceSdkError {
  /// The supplied bytes could not be decoded as an image.
  invalidImage,

  /// No face was detected.
  noFace,

  /// More than one face was detected.
  multipleFaces,

  /// The detected face occupies too little of the input frame.
  faceTooSmall,

  /// The detected face pose is outside the supported frontal range.
  faceNotFrontal,

  /// Required facial landmarks could not be located.
  landmarksMissing,

  /// The capture did not pass image-quality checks.
  poorQuality,

  /// A tested presentation attack was detected.
  spoofDetected,

  /// More frames are required before the liveness decision is ready.
  livenessPending,

  /// The template is malformed or belongs to an incompatible model.
  templateIncompatible,

  /// No valid licence is available for this app and installation.
  licenseInvalid,

  /// The required private model pack is unavailable.
  modelUnavailable,

  /// The native engine is already processing another operation.
  busy,

  /// An unexpected native or inference error occurred.
  internal,
}

/// Exception thrown when an SDK operation cannot produce a valid result.
class FaceSdkException implements Exception {
  /// Creates an exception with a stable [code] and human-readable [message].
  const FaceSdkException(this.code, this.message);

  /// Machine-readable error category.
  final FaceSdkError code;

  /// Human-readable diagnostic message suitable for logs.
  final String message;
  @override
  String toString() => 'FaceSdkException(${code.name}): $message';
}

/// Versioned face embedding created locally from an enrollment capture.
class FaceTemplate {
  /// Creates a template envelope.
  const FaceTemplate({
    required this.embedding,
    this.modelId = currentModelId,
    required this.createdAt,
  });

  /// Identifier of the embedding model expected by this SDK release.
  static const currentModelId = 'mobileFaceNetARCNET-sha256-dfac9cfe-v1';

  /// Normalized embedding values used for one-to-one comparison.
  final List<double> embedding;

  /// Model identifier used to reject incompatible stored templates.
  final String modelId;

  /// UTC time at which the template envelope was created.
  final DateTime createdAt;

  /// Creates a template from a native platform response.
  factory FaceTemplate.fromNative(Map<Object?, Object?> raw) => FaceTemplate(
    embedding: (raw['embedding']! as List)
        .cast<num>()
        .map((value) => value.toDouble())
        .toList(growable: false),
    createdAt: DateTime.now().toUtc(),
  );

  /// Serializes the template into a versioned JSON-compatible envelope.
  Map<String, Object> toJson() => {
    'version': 1,
    'modelId': modelId,
    'createdAt': createdAt.toIso8601String(),
    'embedding': embedding,
  };

  /// Restores and validates a template created by [toJson].
  factory FaceTemplate.fromJson(Map<String, Object?> json) {
    final values = (json['embedding'] as List?)?.cast<num>();
    if (json['version'] != 1 ||
        json['modelId'] is! String ||
        values == null ||
        values.isEmpty ||
        values.any((v) => !v.isFinite)) {
      throw const FaceSdkException(
        FaceSdkError.templateIncompatible,
        'Invalid template envelope.',
      );
    }
    return FaceTemplate(
      embedding: values.map((v) => v.toDouble()).toList(growable: false),
      modelId: json['modelId']! as String,
      createdAt: DateTime.parse(json['createdAt']! as String).toUtc(),
    );
  }
}

/// Capture-quality measurements reported for a detected face.
class FaceQuality {
  /// Creates a set of normalized quality measurements.
  const FaceQuality({
    required this.faceRatio,
    required this.yaw,
    required this.roll,
  });

  /// Detected face size relative to the shorter input dimension.
  final double faceRatio;

  /// Estimated horizontal head rotation in degrees.
  final double yaw;

  /// Estimated in-plane head rotation in degrees.
  final double roll;

  /// Creates quality measurements from a native platform response.
  factory FaceQuality.fromNative(Map<Object?, Object?> raw) => FaceQuality(
    faceRatio: (raw['faceRatio'] as num?)?.toDouble() ?? 0,
    yaw: (raw['yaw'] as num?)?.toDouble() ?? 0,
    roll: (raw['roll'] as num?)?.toDouble() ?? 0,
  );
}

/// Result of a recognition-only or recognition-with-liveness operation.
class VerificationResult {
  /// Creates an immutable verification result.
  const VerificationResult({
    required this.matched,
    required this.similarity,
    required this.livenessRequired,
    required this.livenessPassed,
    this.livenessReady = false,
    this.livenessSampleCount = 0,
    required this.livenessScore,
    required this.spoofLatched,
    required this.quality,
  });

  /// Whether all required recognition and liveness gates passed.
  final bool matched;

  /// Cosine similarity between the probe and enrolled template.
  final double? similarity;

  /// Whether this operation required passive liveness.
  final bool livenessRequired;

  /// Latest liveness decision, or `null` when no score was produced.
  final bool? livenessPassed;

  /// Whether the configured multi-frame liveness window is complete.
  final bool livenessReady;

  /// Number of liveness samples currently contributing to the decision.
  final int livenessSampleCount;

  /// Fused passive-liveness score, when available.
  final double? livenessScore;

  /// Whether spoof evidence remains latched for the current camera session.
  final bool spoofLatched;

  /// Capture-quality measurements for the processed face.
  final FaceQuality quality;
}
