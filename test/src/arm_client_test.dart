import 'package:arm_tooling/arm_tooling.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ArmClient', () {
    test('runTracked records handled failures with stable issue ids', () async {
      final sink = _FakeArmSink();
      final client = ArmClient(
        sink: sink,
        appId: 'test_app',
        environment: 'test',
      );

      Future<void> action() {
        throw StateError('submit failed for record 42');
      }

      await expectLater(
        client.runTracked<void>(
          feature: 'lead_capture',
          operation: 'submit',
          severity: ArmSeverity.moderate,
          recoverySnapshotBuilder: () => <String, dynamic>{'recordId': 42},
          action: action,
        ),
        throwsStateError,
      );

      await expectLater(
        client.runTracked<void>(
          feature: 'lead_capture',
          operation: 'submit',
          severity: ArmSeverity.moderate,
          recoverySnapshotBuilder: () => <String, dynamic>{'recordId': 99},
          action: action,
        ),
        throwsStateError,
      );

      expect(sink.requests, hasLength(2));
      expect(sink.requests.first.handled, isTrue);
      expect(sink.requests.first.fingerprint, sink.requests.last.fingerprint);
      expect(sink.requests.first.recoverySnapshot?['recordId'], equals(42));
      expect(sink.requests.last.recoverySnapshot?['recordId'], equals(99));
    });

    test('captures breadcrumbs and sanitizes nested data', () async {
      final sink = _FakeArmSink();
      final client = ArmClient(
        sink: sink,
        appId: 'test_app',
        environment: 'test',
        maxBreadcrumbs: 2,
      );

      client.addBreadcrumb('step 1', data: <String, dynamic>{'raw': Object()});
      client.addBreadcrumb('step 2');
      client.addBreadcrumb('step 3');

      await expectLater(
        client.captureException(
          error: ArgumentError('bad value'),
          stackTrace: StackTrace.current,
          feature: 'auth',
          operation: 'login',
        ),
        completes,
      );

      final request = sink.requests.single;
      expect(request.breadcrumbs, hasLength(2));
      expect(request.breadcrumbs.first.message, equals('step 2'));
      expect(request.context['appId'], equals('test_app'));
    });
  });
}

class _FakeArmSink implements ArmSink {
  final List<ArmCaptureRequest> requests = <ArmCaptureRequest>[];

  @override
  Future<ArmCaptureResult> record(ArmCaptureRequest request) async {
    requests.add(request);
    return ArmCaptureResult(
      caseId: 'ARM-TEST',
      issueId: 'issue-test',
      fingerprint: request.fingerprint,
      severity: request.severity,
      caseIdExposed: request.severity.exposesCaseId,
    );
  }
}
