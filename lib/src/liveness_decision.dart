import 'dart:collection';

/// Compatibility baseline only; calibrate thresholds on representative data.
class PassiveLivenessDecision {
  /// Number of consecutive samples used by the compatibility decision window.
  static const windowSize = 4;

  /// Default median score required for a live decision.
  static const liveThreshold = 0.75;

  /// Score below which a sample contributes to the spoof latch.
  static const spoofRunThreshold = 0.40;

  /// Consecutive low-score samples required to latch spoof evidence.
  static const spoofRunLength = 3;

  /// Minimum duration covered by a low-score run before it is latched.
  static const spoofRunSpan = Duration(milliseconds: 600);
  final Queue<double> _scores = Queue<double>();
  int _lowRun = 0;
  DateTime? _lowRunStarted;
  bool _latched = false;

  /// Whether spoof evidence is latched for the current session.
  bool get spoofLatched => _latched;

  /// Whether the decision window contains [windowSize] samples.
  bool get ready => _scores.length == windowSize;

  /// Median of the current decision window, or `null` when it is empty.
  double? get median {
    if (_scores.isEmpty) return null;
    final v = _scores.toList()..sort();
    return v.length.isOdd
        ? v[v.length ~/ 2]
        : (v[v.length ~/ 2 - 1] + v[v.length ~/ 2]) / 2;
  }

  /// Whether the complete window currently passes the compatibility threshold.
  bool get isLive => ready && !_latched && median! >= liveThreshold;

  /// Adds one normalized liveness score captured at [time].
  void add(double value, DateTime time) {
    if (!value.isFinite || value < 0 || value > 1) {
      throw ArgumentError.value(value, 'value');
    }
    _scores.addLast(value);
    if (_scores.length > windowSize) _scores.removeFirst();
    if (value < spoofRunThreshold) {
      _lowRunStarted ??= time;
      _lowRun++;
      if (_lowRun >= spoofRunLength &&
          time.difference(_lowRunStarted!) >= spoofRunSpan) {
        _latched = true;
      }
    } else {
      _lowRun = 0;
      _lowRunStarted = null;
    }
  }

  /// Clears samples while preserving any latched spoof state.
  void clearWindow() {
    _scores.clear();
    _lowRun = 0;
    _lowRunStarted = null;
  }

  /// Clears both the decision window and latched spoof state.
  void reset() {
    clearWindow();
    _latched = false;
  }
}
