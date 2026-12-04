# Roblox extension

People use Roblox to build and run experiences. In your project, record who may operate the experience and
which accounts and places they may use. List the commands to build and release it, along with the rollback target.
Use an isolated test destination during development. Before you save, upload, or release, confirm the place and account.

- Follow the [platform guide](docs/ROBLOX.md) to work in Studio, check that data persists, and test an experience in the same client its users run.
- Use [Generate](https://github.com/voidmeld/generate) for asset delivery, permission grants and readback of asset ownership and moderation status.
- Use the [Open Cloud module](../../docs/api.md#open-cloud) to publish a place version after checking that the key belongs to the operator, can write only places in the target universe, and that the destination universe belongs to the expected group.

After an uncertain publication, `place-recovery.inspect(attempt, host)` verifies
the retained attempt bytes and compares the destination update time with the pending
record's timestamp. The returned evidence supports the caller's disposition. A change
during that interval cannot identify a specific published version.

Use `place-plan.freeze(entries, prefetch, fingerprint)` to bind all declared inputs
to the frozen plan. A missing input returns its caller-supplied diagnostic and no
partial manifest. To checkpoint progress, `place-plan.update(store, active, revision,
previous, bytes)` verifies both retained records and advances the active pointer
after the revision write passes readback. Use the same serialized writer as activation.

`place-progress.record` merges receipt digests and records completed targets from
a batch, including partial completion. Its result indicates whether evidence warrants
a checkpoint. `incomplete` tests whether more targets remain in a frozen or held
batch. `checkpoint` persists the current plan before verification, reports the result
and persists the resulting evidence even when verification returns a refusal.
