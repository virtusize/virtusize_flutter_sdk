---
name: increment-virtusize-flutter-sdk-version
description: Bump the Virtusize Flutter SDK (virtusize_flutter_sdk) version in one go - pubspec.yaml, the iOS podspec, the README snippets, and the CHANGELOG section - and optionally move the native Android / iOS SDK pins with `--android` / `--ios`. Use when asked to increment, bump, or prepare a release version of the Flutter SDK, or to update the native SDK versions it depends on. Target is patch+1 by default, or `--release X.Y.Z`.
argument-hint: "[--release X.Y.Z] [--android X.Y.Z] [--ios X.Y.Z] [--dry-run]"
allowed-tools: Bash(.claude/skills/increment-virtusize-flutter-sdk-version/scripts/bump-version.sh *), Bash(git describe *), Bash(git log *), Bash(git diff *), Bash(git tag *)
---

# Increment virtusize_flutter_sdk version

The plugin version is a literal in several files, and most releases exist to pick up a new native
SDK. This skill moves the plugin version and, when asked, the native pins, and never rewrites
released changelog entries.

## Run

From the `virtusize_flutter_sdk` repo root:

```bash
.claude/skills/increment-virtusize-flutter-sdk-version/scripts/bump-version.sh $ARGUMENTS
```

Always run `--dry-run` first, show the user the plan, then run for real.

### How the target version is chosen

The current version is `version:` in `pubspec.yaml` (the single source of truth; it is what pub.dev
publishes).

1. `--release X.Y.Z` given: use it as-is (leading `v` is stripped). Must be newer than the current
   version and not already a git tag.
2. No `--release`:
   - Newest `## X.Y.Z` in `CHANGELOG.md` equals the current version: bump the patch number.
   - Newest changelog entry is newer than the code: that entry is the target (changelog written
     first, code catches up).
   - Newest changelog entry is older than the code: the script stops; fix the changelog or pass
     `--release`.

### Native SDK pins

`--android X.Y.Z` and `--ios X.Y.Z` are independent and optional; without them the native pins are
only printed in the header, not changed.

- Only pin a native version that is already published (Maven Central for Android, CocoaPods trunk
  for iOS). If the user says "latest", check the registry or the released tags of
  `integration_android` / `integration_ios` rather than their working trees, which may be ahead of
  what is published.
- When the script creates the changelog section it writes
  `* Update native SDK support to Android A & iOS I` (or just the platform given). When the section
  already exists it prints the line for you to add by hand.

### What the script touches

| File | What |
| --- | --- |
| `pubspec.yaml` | `version:` |
| `ios/virtusize_flutter_sdk.podspec` | `s.version`; with `--ios`, `s.dependency 'Virtusize', '~> X.Y.Z'` |
| `android/build.gradle` | only with `--android`: `ext.virtusize_version` |
| `README.md`, `README-JP.md` | `virtusize_flutter_sdk: ^X.Y.Z` install snippet |
| `CHANGELOG.md` | a `## X.Y.Z` section is inserted on top when missing |
| `example/pubspec.lock` | the `virtusize_flutter_sdk` entry, when the file exists (git-ignored, local only) |

Replacements match the surrounding pattern, not the old number, so a pin that drifted behind is
fixed too. A `WARN pattern not found` line means a file changed shape: fix the `rewrite` line in the
script rather than editing by hand. The final "Leftover" list shows tracked files that still mention
the old version; decide whether each one is the plugin version and, if so, add a `rewrite` line.

## After the script

1. Show `git diff --stat` to the user.
2. If a TODO placeholder was inserted, draft the notes from
   `git log <previous-tag>..HEAD --oneline` and replace the TODO line. Style: `* ` bullets, one per
   user-visible change. pub.dev rejects a release whose changelog has no section for the version,
   so never leave it empty or with the TODO in place.
3. Do not commit, tag, or publish unless asked. The usual sequence is:

   ```bash
   git commit -am "Increment build version"
   git tag X.Y.Z            # plain X.Y.Z, no "v" prefix
   ```

   Publishing is the manual "Publish to pub.dev" workflow (`.github/workflows/publish.yml`,
   `workflow_dispatch`), run from the branch that contains the bump. pub.dev versions are permanent,
   so confirm with the user first.

## Gotchas

- `--release` does not have to be a patch bump; `2.3.0` or `3.0.0` work the same.
- `android/build.gradle` has `version = "1.0-SNAPSHOT"` at the top. That is the Gradle module
  version, not the plugin version; leave it.
- After changing the iOS native pin, the example app needs `pod install --repo-update` in
  `example/ios` (or a clean `flutter run`) before it resolves the new pod.
- The script only edits files. A dirty working tree is fine, but check `git diff` so unrelated
  changes are not swept into the version commit by `git commit -a`.
