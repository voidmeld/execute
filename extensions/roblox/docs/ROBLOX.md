# Roblox operations

Use a dedicated least-privilege operator account and group ownership for experiences and durable assets. Keep credentials out of source, logs, and agent messages.

## Choose a check

| Claim | Where to check |
| --- | --- |
| Source builds / pure logic | Static checks and focused specs |
| Engine calls | Headless engine with isolated test data |
| User interaction | Scripted play on candidate with ordinary controls |
| Shipped change | Played client at allowed destination with running revision confirmed |

For rollback, ship the last accepted revision via the normal command and read back place, owner, privacy, access, and version.

## Studio and source sync

One driver per Studio window and one synchronizer per script tree; inspect actual instances/source after mount changes before Play. Use `StudioTestService` for multi-client tests, verify probe ownership, stop Play with native controls, and preserve Edit. Wait for replicated instances at point of use.

## Captures

Capture the assigned client window (Studio automation can omit world-space labels). Record candidate, device, and input; release held input when done.

## Live clients and persistence

- Confirm place, account, and direct-join access; one client per test identity at a time; reconcile profile leases on stall.
- Never test against production DataStores; verify leases, fencing, write order, close, recovery, attribute/store limits, and server authority on isolated data.

## Assets

Verify rights, creator, dependencies, and consumer before upload; inspect for scripts/capabilities; quarantine rejected/warned assets; never switch accounts to retry a refusal. Read back ID, ownership, permissions, and moderation; keep private and off sale. Preview animations with `AnimationClipProvider:RegisterActiveAnimationClip` + `Animator:StepAnimations`; serialize with `SerializationService:SerializeInstancesAsync({clip})`. For generated assets, see [ROBLOX-GENERATIVE-ASSETS.md](ROBLOX-GENERATIVE-ASSETS.md).
