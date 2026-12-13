# Production deployment

Deployed December 4, 2026 (December 5 UTC) beside Littlebear on
`147.182.181.182`. Mobile builds use `https://alexanderosherrasskinklosky.com`.
Caddy routes only `/v1/register` and `/v1/notify` to `127.0.0.1:7780`.
The existing site routes are retained. Caddy limits push request bodies to 64 KB;
the C service also enforces its own body, signature, replay, and rate limits.

- systemd unit: `icare-push.service`, enabled at boot, user `icare-push`.
- executable: `/opt/icare-push/push_notification_service`, a symlink into
  `/opt/icare-push/releases/`.
- environment: `/etc/icare-push/environment`.
- credentials: `/etc/icare-push/service-account.json`, owned by `icare-push`, 0600.
- address encryption key: `/etc/icare-push/address.key`, same owner and mode.
- operational ledger: `/var/lib/icare-push/state.sqlite`.
- private build source and verification tools: `/root/icare-push-deploy/`.
- proxy configuration: `/etc/caddy/Caddyfile`, with a timestamped
  `Caddyfile.before-icare-push-*` backup from deployment.

The dedicated Firebase service account is
`icare-push@do-do-online.iam.gserviceaccount.com`. Its custom role
`projects/do-do-online/roles/icarePushSender` grants only
`cloudmessaging.messages.create`. Credentials are not committed to this repo.
Preserve the address key across updates; replacing it invalidates published
addresses. Preserve the SQLite ledger to retain replay/delivery protection.

## Checks

On the server:

```sh
systemctl is-active icare-push littlebear caddy
curl --fail http://127.0.0.1:7780/health
journalctl -u icare-push --since '10 minutes ago'
```

Deployment validation passed the C integration suite on Ubuntu 24.04,
real HTTPS signed registration, replay and forged-signature rejection, and
Google OAuth plus FCM `validate_only` against a registered iPhone installation.
Android's signed registration was also accepted by the live service. Both
registered devices' sealed addresses were confirmed through live Littlebear
fact reads using the service's own retrieval implementation.
No test notification was sent during initial deployment.

The shared-heart update is deployed as `20261205T004715Z-hearts`. Schema v8 adds
the shared `heartKey`; the service compares it to the recipient's heart and
deduplicates a client-provided notification ID. Mobile completion handling now
uses a durable outbox with one notification per recipient/heart/assigned date.
Tests cover offline restart, rechecking, cancellation, shared repeat hearts,
and native Dart → C → real Littlebear → mock FCM. Actual on-device receipt is a
separate check; these automated tests do not claim delivery to a physical phone.

The current release is `20261205T011024Z-client-text` (SHA-256
`a5c4e86b49c378f17b3c395c556b353ddfb58e9cd6ea372e9989d53e92b16269`).
Requests now include the client-selected task title plus a subtitle and delivery
ID for each recipient. The service fetches only authorization facts, never
titles or nicknames. iOS uses a native alert subtitle; Android uses the body.
The Ubuntu integration suite and native Dart → Littlebear → mock FCM test pass,
including distinct recipient subtitles and duplicate suppression. The address
key and operational ledger were preserved; all three services remained healthy.
Live HTTPS signature/replay checks and FCM `validate_only` also pass with the
new iOS title/subtitle payload. Validation sends no notification to the device.

## Updates and rollback

Build and test a new release before replacing the executable symlink, then
restart `icare-push`. Keep the previous release to roll back by restoring its
symlink and restarting the unit. Do not replace the key or ledger during rollback.
Validate Caddy configuration before reloading. To remove public push routes,
restore the deployment's Caddy backup (after checking for subsequent unrelated
edits), validate, and reload Caddy. The service can be stopped independently of
Littlebear and the website.
