# Package reference

## Package skills

Run `lute run .lpm/execute@<commit>/tools/package-skills.luau` from the consumer root after installing packages.
It reads every package in `pkg.lock.luau`, including transitive dependencies. It discovers both `.agents/skills/*/SKILL.md` and `skills/*/SKILL.md` at each pinned repository root. Within a package, the first layout wins when both contain the same skill.
It writes a portable `<package>-<skill>` pointer into both repository skill directories, adding the package prefix only if needed. [Codex](https://learn.chatgpt.com/docs/build-skills) and [Antigravity](https://antigravity.google/docs/skills/) use `.agents/skills`. [Claude](https://code.claude.com/docs/en/skills) uses `.claude/skills`.

Run it again to update pins and delete retired pointers. It preserves hand-authored skills and other files in the same directory.
If two versions publish the same skill, the direct dependency takes precedence. Resolve other name collisions before installing.
When a package republishes another installed package's namesake guide with matching frontmatter, the catalog keeps the owning package's copy.
Use `--check` to report drift without writing files. Commit the generated pointers with the lock.

## Package notices

From the consumer root, run this after `lute pkg install --vendor`:

```sh
lute run .lpm/execute@<commit>/tools/package-notices.luau build/ThirdPartyNotices.luau
```

The generated module returns a table keyed by the package keys in `pkg.lock.luau`, including dev and transitive packages.
Each entry has `name`, the locked `version` (tag or commit), `license` (the manifest ID), `licenseText` and `thirdPartyNotices`.
Local path packages use their declared version. Notices named `THIRD_PARTY_NOTICES` with or without an extension are keyed by file path.
The tool reads the pinned package root in the Loom store and its content root, so a source-only mount can still carry root notices.
An absent license file or ID fails the step. Keep the generated file alongside your build outputs.

Repeat the command with `--check` to fail if the generated file differs from the installed pins.
Pass Rojo project filenames after `--check` to also verify that each mounts the module under `ReplicatedStorage.ThirdPartyNotices`.
The project check rejects unlocked `.lpm` package mounts. For a top-level mirror with one directory per dependency alias, pass `--mirror <directory>` before the filenames.
