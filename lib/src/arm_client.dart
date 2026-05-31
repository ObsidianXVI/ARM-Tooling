import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import 'arm_capture_result.dart';
import 'arm_fingerprint.dart';
import 'arm_sink.dart';
import 'arm_types.dart';

class ArmClient {
  ArmClient({
    required ArmSink sink,
    required this.appId,
    required this.environment,
    this.contextBuilder,
    this.userIdProvider,
    this.userEmailProvider,
    this.routeProvider,
    this.maxBreadcrumbs = 40,
    this.capturePrints = true,
    this.caseIdExposureThreshold = ArmSeverity.moderate,
  }) : _sink = sink,
       _sessionId = _buildSessionId(appId);

  final ArmSink _sink;
  final String appId;
  final String environment;
  final ArmContextBuilder? contextBuilder;
  final ArmValueProvider? userIdProvider;
  final ArmValueProvider? userEmailProvider;
  final ArmValueProvider? routeProvider;
  final int maxBreadcrumbs;
  final bool capturePrints;
  final ArmSeverity caseIdExposureThreshold;

  final ListQueue<ArmBreadcrumb> _breadcrumbs = ListQueue<ArmBreadcrumb>();
  final String _sessionId;

  String get sessionId => _sessionId;

  void addBreadcrumb(
    String message, {
    String level = 'info',
    String? category,
    Map<String, dynamic>? data,
  }) {
    _breadcrumbs.add(
      ArmBreadcrumb(
        message: message,
        level: level,
        category: category,
        data: _sanitizeMap(data),
        timestamp: DateTime.now().toUtc(),
      ),
    );
    while (_breadcrumbs.length > maxBreadcrumbs) {
      _breadcrumbs.removeFirst();
    }
  }

  ZoneSpecification? createZoneSpecification() {
    if (!capturePrints) return null;
    return ZoneSpecification(
      print: (self, parent, zone, line) {
        addBreadcrumb(
          line,
          level: kDebugMode ? 'debug' : 'info',
          category: 'print',
        );
        parent.print(zone, line);
      },
    );
  }

  Future<ArmCaptureResult> captureException({
    required Object error,
    required StackTrace stackTrace,
    required String feature,
    required String operation,
    ArmSeverity severity = ArmSeverity.low,
    String category = 'exception',
    Map<String, dynamic>? tags,
    ArmSnapshotBuilder? recoverySnapshotBuilder,
    ArmScreenshotCapture? screenshotCapture,
    bool handled = false,
  }) async {
    final message = error.toString();
    final fingerprint = buildArmFingerprint(
      feature: feature,
      operation: operation,
      errorType: error.runtimeType.toString(),
      message: message,
      stackTrace: stackTrace,
    );
    final context = await _buildContext();
    final recoverySnapshot = recoverySnapshotBuilder == null
        ? null
        : _sanitizeMap(await recoverySnapshotBuilder());
    final screenshot = screenshotCapture == null
        ? null
        : await screenshotCapture();
    final request = ArmCaptureRequest(
      severity: severity,
      category: category,
      feature: feature,
      operation: operation,
      message: message,
      errorType: error.runtimeType.toString(),
      stackTrace: stackTrace.toString(),
      fingerprint: fingerprint,
      sessionId: _sessionId,
      breadcrumbs: _breadcrumbs.toList(growable: false),
      context: context,
      tags: _sanitizeMap(tags) ?? const <String, dynamic>{},
      recoverySnapshot: recoverySnapshot,
      screenshot: screenshot,
      handled: handled,
    );
    final result = await _sink.record(request);
    addBreadcrumb(
      'ARM case ${result.caseId} recorded',
      level: 'warn',
      category: 'arm',
      data: <String, dynamic>{
        'issueId': result.issueId,
        'feature': feature,
        'operation': operation,
      },
    );
    return result;
  }

  Future<T> runTracked<T>({
    required String feature,
    required String operation,
    required Future<T> Function() action,
    ArmSeverity severity = ArmSeverity.low,
    String category = 'exception',
    Map<String, dynamic>? tags,
    ArmSnapshotBuilder? recoverySnapshotBuilder,
    ArmScreenshotCapture? screenshotCapture,
    FutureOr<void> Function(ArmCaptureResult result)? onReported,
  }) async {
    try {
      addBreadcrumb(
        '$feature.$operation started',
        level: 'info',
        category: 'operation',
      );
      final result = await action();
      addBreadcrumb(
        '$feature.$operation completed',
        level: 'info',
        category: 'operation',
      );
      return result;
    } catch (error, stackTrace) {
      try {
        final capture = await captureException(
          error: error,
          stackTrace: stackTrace,
          feature: feature,
          operation: operation,
          severity: severity,
          category: category,
          tags: tags,
          recoverySnapshotBuilder: recoverySnapshotBuilder,
          screenshotCapture: screenshotCapture,
          handled: true,
        );
        if (onReported != null) {
          await onReported(capture);
        }
      } catch (captureError) {
        addBreadcrumb(
          'ARM capture failed: $captureError',
          level: 'error',
          category: 'arm',
        );
      }
      rethrow;
    }
  }

  Future<Map<String, dynamic>> _buildContext() async {
    final extra = contextBuilder == null ? null : await contextBuilder!();
    return <String, dynamic>{
      'appId': appId,
      'environment': environment,
      'sessionId': _sessionId,
      'releaseMode': kReleaseMode,
      if (userIdProvider?.call() case final String userId?
          when userId.isNotEmpty)
        'userId': userId,
      if (userEmailProvider?.call() case final String userEmail?
          when userEmail.isNotEmpty)
        'userEmail': userEmail,
      if (routeProvider?.call() case final String route? when route.isNotEmpty)
        'route': route,
      if (_sanitizeMap(extra) case final Map<String, dynamic> safeExtra?
          when safeExtra.isNotEmpty)
        ...safeExtra,
    };
  }

  static String _buildSessionId(String seed) {
    final timestamp = DateTime.now().toUtc().millisecondsSinceEpoch;
    final hash = Object.hash(seed, timestamp).toUnsigned(32).toRadixString(16);
    return 'session-$timestamp-$hash';
  }
}

Map<String, dynamic>? _sanitizeMap(Map<String, dynamic>? value) {
  if (value == null) return null;
  final result = <String, dynamic>{};
  value.forEach((key, rawValue) {
    final safeValue = _sanitizeValue(rawValue, depth: 0);
    if (safeValue != null) {
      result[key] = safeValue;
    }
  });
  return result;
}

dynamic _sanitizeValue(dynamic value, {required int depth}) {
  if (depth > 4) return value.toString();
  if (value == null || value is num || value is bool) {
    return value;
  }
  if (value is String) {
    return value.length <= 2000 ? value : value.substring(0, 2000);
  }
  if (value is DateTime) {
    return value.toUtc().toIso8601String();
  }
  if (value is Map) {
    final result = <String, dynamic>{};
    for (final entry in value.entries.take(20)) {
      result[entry.key.toString()] = _sanitizeValue(
        entry.value,
        depth: depth + 1,
      );
    }
    return result;
  }
  if (value is Iterable) {
    return value
        .take(20)
        .map((item) => _sanitizeValue(item, depth: depth + 1))
        .toList();
  }
  return value.toString();
}
