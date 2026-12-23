# Generative asset production

Workflow from generation to consumer (see [ROBLOX.md](ROBLOX.md) for account, destination, and general asset rules).

## Production line

Conditioned reference -> generated geometry -> safe group-owned durable asset -> source integration -> runtime composition -> played experience. Name the consumer before generating; record prompt, conditioning inputs, tool/provider, output hash, creator, rights, review, and transforms.

## Candidate discipline

- Define family, tier, consumer, silhouette/function, and safety class before generating; test one idea per candidate.
- Never retry a warned/rejected hash or conceal derivative sources.
- Inspect topology, scale, materials, scripts/capabilities, deformation risk, and moderation before upload (use highest risk tier when uncertain). Read back group ownership, privacy, and moderation.

## Temporary staging

Retain staged candidates until durably uploaded and read back (place files can lose opaque meshes/textures; regeneration does not restore originals). Use native job status routes for long runs; diagnose timeouts before retrying. Keep generation origin clear and inspect candidates in clear space.

## Repeated create calls and the creator field

Check durable marker attributes and reconcile with operation records before creating; record IDs after create. Always specify creator explicitly on the first attempt (omitting it silently uses the editor user instead of the group). Read API signatures before unfamiliar live calls.

## Acceptance

Technical validity, safety/rights, visual quality, source integration, runtime composition, and played experience are separate claims. Owner taste acceptance covers only the exact observed artifact. Keep quarantine and provenance evidence immutable outside startup.
