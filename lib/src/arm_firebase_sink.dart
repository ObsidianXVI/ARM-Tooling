import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:firebase_storage/firebase_storage.dart';

import 'arm_capture_result.dart';
import 'arm_sink.dart';
import 'arm_types.dart';

class FirebaseArmSink implements ArmSink {
  FirebaseArmSink({
    required FirebaseFirestore firestore,
    FirebaseStorage? storage,
    this.issuesCollection = 'armIssues',
    this.casesCollection = 'armCases',
    this.screenshotPrefix = 'arm/cases',
  }) : _firestore = firestore,
       _storage = storage;

  final FirebaseFirestore _firestore;
  final FirebaseStorage? _storage;
  final String issuesCollection;
  final String casesCollection;
  final String screenshotPrefix;

  @override
  Future<ArmCaptureResult> record(ArmCaptureRequest request) async {
    final issueId = _issueIdFromFingerprint(request.fingerprint);
    final caseId = _buildCaseId();
    final issueRef = _firestore.collection(issuesCollection).doc(issueId);
    final caseRef = _firestore.collection(casesCollection).doc(caseId);
    final screenshotPath = request.screenshot == null
        ? null
        : '$screenshotPrefix/$issueId/$caseId/${request.screenshot!.name}.${request.screenshot!.extension}';

    await _firestore.runTransaction((transaction) async {
      final issueSnapshot = await transaction.get(issueRef);
      final now = FieldValue.serverTimestamp();
      final issueBase = <String, dynamic>{
        'issueId': issueId,
        'severity': request.severity.wireName,
        'category': request.category,
        'feature': request.feature,
        'operation': request.operation,
        'lastSeenAt': now,
        'lastCaseId': caseId,
      };

      if (!issueSnapshot.exists) {
        transaction.set(issueRef, <String, dynamic>{
          ...issueBase,
          'firstSeenAt': now,
          'firstCaseId': caseId,
          'caseCount': 1,
        });
      } else {
        final existingCount =
            (issueSnapshot.data()?['caseCount'] as num?)?.toInt() ?? 0;
        transaction.update(issueRef, <String, dynamic>{
          ...issueBase,
          'caseCount': existingCount + 1,
        });
      }

      transaction.set(caseRef, <String, dynamic>{
        'caseId': caseId,
        'issueId': issueId,
        'fingerprint': request.fingerprint,
        'severity': request.severity.wireName,
        'category': request.category,
        'feature': request.feature,
        'operation': request.operation,
        'message': request.message,
        'errorType': request.errorType,
        'stackTrace': request.stackTrace,
        'sessionId': request.sessionId,
        'handled': request.handled,
        'context': request.context,
        'tags': request.tags,
        'breadcrumbs': request.breadcrumbs.map((item) => item.toMap()).toList(),
        if (request.recoverySnapshot != null)
          'recoverySnapshot': request.recoverySnapshot,
        if (screenshotPath != null)
          'screenshot': <String, dynamic>{
            'path': screenshotPath,
            'contentType': request.screenshot!.contentType,
          },
        'createdAt': now,
      });
    });

    if (request.screenshot != null &&
        _storage != null &&
        screenshotPath != null) {
      try {
        final ref = _storage.ref(screenshotPath);
        await ref.putData(
          request.screenshot!.bytes,
          SettableMetadata(contentType: request.screenshot!.contentType),
        );
      } catch (_) {}
    }

    return ArmCaptureResult(
      caseId: caseId,
      issueId: issueId,
      fingerprint: request.fingerprint,
      severity: request.severity,
      caseIdExposed: request.severity.index >= ArmSeverity.moderate.index,
    );
  }
}

String _issueIdFromFingerprint(String fingerprint) {
  final digest = sha256.convert(utf8.encode(fingerprint)).toString();
  return 'issue_${digest.substring(0, 24)}';
}

String _buildCaseId() {
  final now = DateTime.now().toUtc();
  final date = [
    now.year.toString().padLeft(4, '0'),
    now.month.toString().padLeft(2, '0'),
    now.day.toString().padLeft(2, '0'),
  ].join();
  final seed = '${now.microsecondsSinceEpoch}-${now.hashCode}';
  final suffix = sha1
      .convert(utf8.encode(seed))
      .toString()
      .substring(0, 8)
      .toUpperCase();
  return 'ARM-$date-$suffix';
}
