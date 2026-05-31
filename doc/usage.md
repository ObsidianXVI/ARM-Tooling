# Usage Guide

This guide covers the main runtime patterns for `arm_tooling`.

## Create the client once

Create one shared `ArmClient` near app startup and inject it through your app's dependency system.

```dart
ArmClient createArmClient() {
  return ArmClient(
    sink: FirebaseArmSink(
      firestore: FirebaseFirestore.instance,
      storage: FirebaseStorage.instance,
    ),
    appId: 'my_flutter_app',
    environment: kReleaseMode ? 'production' : 'debug',
    userIdProvider: () => FirebaseAuth.instance.currentUser?.uid,
    userEmailProvider: () => FirebaseAuth.instance.currentUser?.email,
    routeProvider: () => AppRouteContext.instance.currentRoute,
    contextBuilder: () => AppRouteContext.instance.snapshot(),
  );
}
```

## Capture unhandled failures

Wrap startup in `ArmBootstrap.runGuarded()`:

```dart
await ArmBootstrap.runGuarded(
  client: armClient,
  body: () async {
    runApp(MyApp(armClient: armClient));
  },
);
```

This captures:

- `FlutterError` failures
- `PlatformDispatcher` errors
- zone-level async exceptions

## Track risky operations

Use `runTracked()` around writes, submissions, import flows, payments, or onboarding steps where you want:

- consistent classification
- recovery snapshots
- an exposed case ID for user support

```dart
await armClient.runTracked<void>(
  feature: 'lead_capture',
  operation: 'submit_inquiry',
  severity: ArmSeverity.moderate,
  category: 'data_integrity',
  tags: <String, dynamic>{
    'projectSlug': projectSlug,
    'channel': selectedChannel,
  },
  recoverySnapshotBuilder: () => <String, dynamic>{
    'form': <String, dynamic>{
      'name': nameController.text.trim(),
      'email': emailController.text.trim(),
    },
  },
  action: () async {
    await repository.submitInquiry(...);
  },
  onReported: (result) {
    if (result.caseIdExposed) {
      debugPrint('Support reference: ${result.caseId}');
    }
  },
);
```

## Record handled exceptions directly

If you already have a catch block, call `captureException()`:

```dart
try {
  await syncJob.run();
} catch (error, stackTrace) {
  final result = await armClient.captureException(
    error: error,
    stackTrace: stackTrace,
    feature: 'background_sync',
    operation: 'pull_remote_state',
    severity: ArmSeverity.low,
    category: 'sync',
    handled: true,
  );

  debugPrint('ARM case: ${result.caseId}');
}
```

## Add screenshot capture

Wrap the relevant UI subtree:

```dart
final boundaryController = ArmCaptureBoundaryController();

ArmCaptureBoundary(
  controller: boundaryController,
  child: YourScreenBody(),
);
```

Pass the capture callback when reporting:

```dart
await armClient.runTracked<void>(
  feature: 'checkout',
  operation: 'submit_payment',
  severity: ArmSeverity.serious,
  category: 'ui_failure',
  screenshotCapture: boundaryController.capturePng,
  action: () async {
    await checkoutRepository.submit(...);
  },
);
```

If screenshot upload fails, the incident is still written to Firestore.

## Recommended severity model

Use a consistent severity convention across apps:

- `ArmSeverity.low` for diagnostics and non-blocking errors
- `ArmSeverity.moderate` for failed user actions or possible data loss
- `ArmSeverity.serious` for confirmed integrity risk, corrupted state, or major feature failure

## What gets written

`FirebaseArmSink` writes:

- one issue summary document per fingerprint in `armIssues`
- one case document per occurrence in `armCases`

The issue summary stays lightweight for client-side deduplication. Detailed diagnostics, recovery payloads, and screenshot metadata belong in the case record.
