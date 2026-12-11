# Release history

The repository tags identify each released revision. Run `git tag --list 'v*' --sort=-version:refname` to list them.
To inspect changes between two tags, run `git log --first-parent --oneline <older-tag>..<newer-tag>`.

## 0.43.1

Keep the fetched trunk revision stable when another fetch rewrites `FETCH_HEAD` during a landing batch.

## 0.43.0

A queued entry whose release reason names a fix runs its landing checks alone ahead of ordinary entries, so an unrelated failure cannot delay it during batch bisection.
