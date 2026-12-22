# Roblox extension

People use Roblox to build and run experiences. In your project, record who may operate the experience and
which accounts and places they may use. List the commands to build and release it, along with the rollback target.
Use an isolated test destination during development. Before you save, upload, or release, confirm the place and account.

- Follow the [platform guide](docs/ROBLOX.md) to work in Studio, check that data persists, and test an experience in the same client its users run.
- Use [Generate](https://github.com/voidmeld/generate) for asset delivery, permission grants and readback of asset ownership and moderation status.
- Optionally build on the [Voidmeld ecosystem](docs/ECOSYSTEM.md): libraries for scenes and designs, interfaces, game systems, asset generation and evidence.
- Use the [Rojo endpoint module](../../docs/api/roblox.md#rojo-endpoint) to reopen a Studio place already synced to its Rojo server.
- Use the [Open Cloud module](../../docs/api/roblox.md#open-cloud) to publish a place version after checking that the key belongs to the operator, can write only places in the target universe, and that the destination universe belongs to the expected group.
- Use a [place transaction](../../docs/api/roblox.md#publish-several-places-as-one-transaction) to publish several places so that a crash never leaves the result in doubt.
- Use [publish targets](../../docs/api/roblox.md#publish-targets) to build and publish one commit to several places, and the [post-publish smoke](../../docs/api/roblox.md#post-publish-smoke) to record what a user meets there.
- Start a new project on the ecosystem libraries with the [ecosystem scaffold](docs/ECOSYSTEM.md#start-a-project).
