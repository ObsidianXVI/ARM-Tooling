# ARM Tooling Agent Notes

## Scope

This package is intentionally generic. Keep project-specific routing, user roles, form labels, and recovery policies outside the package and wire them in from the host app.

## Directory guide

- `lib/src/arm_client.dart`: public capture and tracked-operation API.
- `lib/src/arm_bootstrap.dart`: Flutter, dispatcher, and zone wiring.
- `lib/src/arm_firebase_sink.dart`: Firestore and Firebase Storage persistence.
- `lib/src/arm_capture_boundary.dart`: optional screenshot capture helper.
- `lib/src/arm_fingerprint.dart`: deterministic dedupe logic.

## Constraints

- Keep storage writes optional. Firestore-only mode must continue to work.
- Preserve low runtime overhead. Avoid polling, streams, or heavyweight background work.
- Do not add project-specific Firebase rules here. Those belong in the consuming app.
- Prefer additive schema changes. Existing case and issue documents should remain readable after upgrades.
