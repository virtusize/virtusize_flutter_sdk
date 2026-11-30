---
name: increment-virtusize-flutter-sdk-version
description: Bump the Virtusize Flutter SDK (virtusize_flutter_sdk) version in one go - pubspec.yaml, the README snippets, and the CHANGELOG section - and optionally move the native Android / iOS SDK pins with `--android` / `--ios`. Use when asked to increment, bump, or prepare a release version of the Flutter SDK, or to update the native SDK versions it depends on. Target is patch+1 by default, or `--release X.Y.Z`. Finishes with `--commit`: an "Increment version: X.Y.Z" commit, the X.Y.Z tag, and a push of both, then prints the "Release Updates" announcement message and the GitHub release notes.
argument-hint: "[--flutter [X.Y.Z] | --release X.Y.Z] [--android X.Y.Z|latest] [--ios X.Y.Z|latest] [--native-latest] [--pins-only] [--dry-run] | --commit [--no-push] [--dry-run] | --message | --github-notes"
allowed-tools: Bash(.claude/skills/increment-virtusize-flutter-sdk-version/scripts/bump-version.sh *), Bash(git describe *), Bash(git log *), Bash(git diff *), Bash(git tag *)
---

# Increment virtusize_flutter_sdk version

The plugin version is a literal in several files, and most releases exist to pick up a new native
SDK. This skill moves the plugin version and, when asked, the native pins, never rewrites
released changelog entries, and then commits, tags, and pushes the result.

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
   - `CHANGELOG.md` starts with a pending `## Changes` / `### Changes` section, or its newest
     `## X.Y.Z` equals the current version: bump the patch number.
   - Newest changelog entry is newer than the code: that entry is the target (changelog written
     first, code catches up).
   - Newest changelog entry is older than the code: the script stops; fix the changelog or pass
     `--release`.

### Which version each option moves

| Option | Moves |
| --- | --- |
| `--flutter` (or no option) | Only the Flutter SDK's own version, to patch+1. Native pins stay as they are. |
| `--flutter X.Y.Z` (same as `--release X.Y.Z`) | Only the Flutter SDK's own version, to `X.Y.Z`. |
| `--android X.Y.Z` | The native Android SDK the plugin depends on. This does not release or change the Android SDK itself. |
| `--ios X.Y.Z` | The native iOS SDK the plugin depends on. This does not release or change the iOS SDK itself. |
| `--android latest` / `--ios latest` | That native pin, to the newest published version: Maven Central for Android, the newest `X.Y.Z` git tag of `integration_ios` for iOS. |
| `--native-latest` | Both native pins to their newest published versions (same as `--android latest --ios latest`). |

The Flutter SDK's own version is bumped on every run; `--android` / `--ios` add a native pin change
to that same bump.

`--pins-only` is the exception, used by the `upgrade-virtusize-flutter-sdk-native-sdks` skill: it
moves the native pins (both to latest unless `--android` / `--ios` name a version), adds the
`* Update native SDK support to ...` line under the pending `Changes` heading (created as
`### Changes:` when missing), and leaves the Flutter version, commit, tag, and push alone. A later
plain bump releases it: the pending heading becomes `## X.Y.Z` with that line in it.

### Native SDK pins

`--android X.Y.Z` and `--ios X.Y.Z` are independent and optional; without them the native pins are
only printed in the header, not changed.

- iOS is Swift Package Manager only (no podspec). The native iOS pin is the
  `integration_ios.git", from: "X.Y.Z"` line in `ios/virtusize_flutter_sdk/Package.swift`, and an
  iOS version is usable as soon as its git tag is pushed.
- Only pin a native version that is already published (Maven Central for Android, a pushed tag of
  `integration_ios` for iOS). When the user says "latest" or "upgrade the native SDKs", use
  `--native-latest` (or `latest` for one platform): the script reads Maven Central and the remote
  git tags, so an Android version that is tagged but not yet on Maven Central is not picked up. It
  needs network access.
- A platform that is already on its latest version is left alone and is not mentioned in the
  changelog line; the header says so. If both are already latest, only the Flutter version is bumped
  - tell the user and ask whether they still want the release.
- When the script creates the changelog section it writes
  `* Update native SDK support to Android A & iOS I` (or just the platform given). When the section
  already exists it prints the line for you to add by hand.

### What the script touches

| File | What |
| --- | --- |
| `pubspec.yaml` | `version:` |
| `ios/virtusize_flutter_sdk/Package.swift` | only with `--ios`: the `integration_ios` package version (`from: "X.Y.Z"`) |
| `android/build.gradle` | only with `--android`: `ext.virtusize_version` |
| `README.md`, `README-JP.md` | `virtusize_flutter_sdk: ^X.Y.Z` install snippet |
| `CHANGELOG.md` | a topmost pending `## Changes` / `### Changes` heading is renamed to `## X.Y.Z`, keeping the notes under it; otherwise a `## X.Y.Z` section is inserted on top when missing |
| `example/pubspec.lock` | the `virtusize_flutter_sdk` entry, when the file exists (git-ignored, local only) |

Replacements match the surrounding pattern, not the old number, so a pin that drifted behind is
fixed too. A `WARN pattern not found` line means a file changed shape: fix the `rewrite` line in the
script rather than editing by hand. The final "Leftover" list shows tracked files that still mention
the old version; decide whether each one is the plugin version and, if so, add a `rewrite` line.

### One release, one changelog section

Everything under the pending `Changes` heading is released together, under one version heading:
the script renames that heading to the target version and keeps every line beneath it.

- Never split the pending notes across several versions, and never create a version heading per
  change. Three pending lines become three lines under the one new version.
- Never move a pending line into an older, already released section, and never add, rename, or
  re-create released sections, even when the git history suggests a line shipped earlier.
- If the pending notes look wrong (a line that seems to belong to an earlier release, a fix that is
  not in the code), leave the changelog as the script wrote it and tell the user what you saw.
- New notes written before the next bump go under a single pending `Changes` heading at the top;
  add lines to it instead of starting another heading.

## After the script

1. Show `git diff --stat` to the user.
2. If a TODO placeholder was inserted, draft the notes from
   `git log <previous-tag>..HEAD --oneline` and replace the TODO line. Style: `* ` bullets, one per
   user-visible change. pub.dev rejects a release whose changelog has no section for the version,
   so never leave it empty or with the TODO in place.
3. Commit, tag, and push. This is part of the skill; do it once the release notes are in place,
   unless the user asked for the bump only:

   ```bash
   .claude/skills/increment-virtusize-flutter-sdk-version/scripts/bump-version.sh --commit --dry-run   # show the plan
   .claude/skills/increment-virtusize-flutter-sdk-version/scripts/bump-version.sh --commit
   ```

   It commits `Increment version: X.Y.Z` containing only the version files and changelogs (other
   modified or staged files are left alone), creates the annotated tag `X.Y.Z` (no `v` prefix), and
   pushes the current branch plus the tag to its remote in one atomic push. Before running it:
   - Look at the dry-run file list and `git diff` of those files. A listed file is committed whole,
     so unrelated edits inside one (for example extra changelog lines) go along with it.
   - It refuses to run while a `TODO` is left under the version's changelog heading.
   - It pushes whatever branch is checked out. If that is not the release branch, check with the
     user first, or use `--commit --no-push` to stop after the local commit and tag.
   - If the push is rejected (protected branch, hook, remote ahead), the commit and tag stay local;
     fix the cause and re-run `--commit`, which skips the steps already done.

   Nothing is published by the push: pub.dev publishing is the manual "Publish to pub.dev" workflow
   (`.github/workflows/publish.yml`, `workflow_dispatch`). pub.dev versions are permanent, so do not
   start it unless asked.

4. Release message. `--commit` ends by printing the announcement for the new version, and
   `--message` prints it again at any time without changing anything:

   ```bash
   .claude/skills/increment-virtusize-flutter-sdk-version/scripts/bump-version.sh --message
   ```

   The script builds it from the version's changelog section, in this shape:

   ```
   Release Updates:

   New <repo> X.Y.Z released.

   Changes:

   <one line per changelog entry>


   Sample apps updated and distributed to Google Play Store and Apple Test Flight
   ```

   Give that message to the user as the last thing in the reply, in a code block, after editing it:
   - After each changelog line, add one or two plain sentences saying what changed for the
     integrator or shopper. Take them from `git log -p <previous-tag>..X.Y.Z`, not from guesses;
     leave a line as it is when the diff adds nothing worth saying.
   - Keep the "Sample apps ..." line only when the sample apps were built and distributed for
     this version. Otherwise drop it and tell the user it was dropped.
   - When the user released several SDKs in one session, join them into one message: a single
     "Release Updates:" header, then one "New ... released." block per SDK.

5. GitHub release notes. `--commit` also prints the body for the GitHub release of the tag, and
   `--github-notes` prints it again at any time without changing anything:

   ```bash
   .claude/skills/increment-virtusize-flutter-sdk-version/scripts/bump-version.sh --github-notes
   ```

   It follows GitHub's own release layout:

   ```markdown
   ## What's Changed

   <the version's changelog section, exactly as written>

   **Full Changelog**: https://github.com/<org>/<repo>/compare/<previous tag>...X.Y.Z
   ```

   Bullets, `Fix:` / `Feature:` prefixes, and any `###` platform sub-sections are kept. The compare
   link runs from the newest `X.Y.Z` tag below the current version to the current version; the
   line is left out when there is no earlier tag or the remote is not on GitHub. Give the notes to
   the user in their own code block, unedited, next to the release message from step 4. Do not
   create the GitHub release yourself unless asked.

## Gotchas

- `--release` does not have to be a patch bump; `2.3.0` or `3.0.0` work the same.
- `android/build.gradle` has `version = "1.0-SNAPSHOT"` at the top. That is the Gradle module
  version, not the plugin version; leave it.
- After changing the iOS native pin, rebuild the example with the Flutter tool (`flutter run` or
  `flutter build ios`) so Xcode re-resolves the Swift package; the `Package.resolved` files under
  `example/ios` then show the new version.
- A dirty working tree is fine: `--commit` only commits the version files and changelogs.
