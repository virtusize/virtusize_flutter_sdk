---
name: upgrade-virtusize-flutter-sdk-native-sdks
description: Upgrade the Virtusize Flutter SDK (virtusize_flutter_sdk) to the latest published native Android and iOS SDK versions - the Android pin in android/build.gradle and the integration_ios pin in ios/virtusize_flutter_sdk/Package.swift - together with the Flutter SDK's own patch bump and changelog line. Use when asked to upgrade, update, or sync the Flutter SDK with the latest (or given) native Android / iOS SDKs. Finishes with `--commit`: an "Increment version: X.Y.Z" commit, the X.Y.Z tag, a push of both, the release message and the GitHub release notes.
argument-hint: "[--android X.Y.Z] [--ios X.Y.Z] [--dry-run] | --commit [--no-push] [--dry-run]"
allowed-tools: Bash(.claude/skills/increment-virtusize-flutter-sdk-version/scripts/bump-version.sh *), Bash(git describe *), Bash(git log *), Bash(git diff *), Bash(git tag *), Bash(git ls-remote *)
---

# Upgrade virtusize_flutter_sdk to the latest native SDKs

The Flutter SDK wraps the native Android SDK (`com.virtusize.android:virtusize`, Maven Central)
and the native iOS SDK (`integration_ios`, Swift Package Manager). This skill moves both pins to
their newest published versions and releases a new Flutter SDK patch version that carries them.

It has no script of its own: it drives the bump script of `increment-virtusize-flutter-sdk-version`
with the native options, so the two skills cannot drift apart. Use that other skill when only the
Flutter SDK's own version should change.

## Run

From the `virtusize_flutter_sdk` repo root. `$ARGUMENTS` decides the form:

| Arguments | Command |
| --- | --- |
| none, or `--dry-run` | `bump-version.sh --native-latest [--dry-run]` |
| `--android X.Y.Z` and/or `--ios X.Y.Z` | `bump-version.sh --android X.Y.Z --ios X.Y.Z [--dry-run]`; a platform that is not named gets `latest` |
| `--commit ...` | `bump-version.sh --commit ...` (the upgrade must already be applied) |

```bash
S=.claude/skills/increment-virtusize-flutter-sdk-version/scripts/bump-version.sh
$S --native-latest --dry-run     # 1. plan
$S --native-latest               # 2. apply
$S --commit --dry-run            # 3. commit plan
$S --commit                      # 4. commit, tag, push, print both release texts
```

Always run the `--dry-run` first and show the user the `native :` line of the plan. The lookup
needs network access (Maven Central and the `integration_ios` git tags).

## What "latest" means

- **Android:** the newest version on Maven Central. A version that is only tagged in
  `integration_android` is not published yet (publishing starts when its GitHub release is
  created) and is not picked up. Do not pin it by hand: Gradle could not resolve it.
- **iOS:** the newest `X.Y.Z` git tag of `integration_ios`. Swift Package Manager resolves tags
  directly, so a pushed tag is usable straight away.

Read the `native :` line of the plan before applying:

- It shows `old -> new` for each platform that moves and says which one is already the latest.
- If the user expects a version that the plan does not show (for example an Android version they
  just tagged), say why it was not picked up and stop for their decision. Do not apply the
  upgrade with a different version than they asked for.
- If both platforms are already on their latest version, nothing native changes and the run
  would only bump the Flutter version. Tell the user and do not apply unless they still want
  the release.

## What changes

| File | What |
| --- | --- |
| `android/build.gradle` | `ext.virtusize_version`, when Android moves |
| `ios/virtusize_flutter_sdk/Package.swift` | the `integration_ios` package version (`from: "X.Y.Z"`), when iOS moves |
| `pubspec.yaml`, `README.md`, `README-JP.md` | the Flutter SDK's own version, patch+1 |
| `CHANGELOG.md` | the section for the new Flutter version |
| `example/pubspec.lock` | the `virtusize_flutter_sdk` entry (git-ignored, local only) |

## After applying

1. Show `git diff --stat` and the two pin lines:
   `git diff -- android/build.gradle ios/virtusize_flutter_sdk/Package.swift`.
2. Changelog. The section for the new version must say which native versions it carries:

   ```markdown
   * Update native SDK support to Android A.B.C & iOS X.Y.Z
   ```

   Name only the platforms that moved. When the script created the section it wrote this line
   itself. When it renamed a pending `## Changes` section it prints the line instead: add it as
   the last bullet of that section, keeping the user's pending notes above it. One release, one
   section: do not start a second heading for the native upgrade.
3. Tell the user what the new native versions bring: the changelog entries of `integration_ios`
   (`CHANGES.md`) and `integration_android` (`CHANGELOG.md`) between the old and the new pin, when
   those repos are checked out next to this one. Do not copy them into this changelog unless asked.
4. Commit, tag, and push with `--commit` (dry run first), unless the user asked for the upgrade
   only. It commits `Increment version: X.Y.Z` with only the version files, the native pins and
   the changelog, tags `X.Y.Z`, and pushes the checked-out branch plus the tag. Nothing is
   published by the push: pub.dev publishing is the manual "Publish to pub.dev" workflow, and
   pub.dev versions are permanent, so do not start it unless asked.
5. Hand over the release message and the GitHub release notes that `--commit` prints, as described
   in steps 4 and 5 of the `increment-virtusize-flutter-sdk-version` skill (`--message` and
   `--github-notes` print them again). In the release message, explain the native upgrade line
   with the native changes found in step 3.

## Gotchas

- `--commit` cannot be combined with `--native-latest`, `--android`, or `--ios`: apply first,
  then commit.
- The Flutter SDK's own version is bumped on every run; a native pin never moves on its own.
- After the iOS pin changes, rebuild the example with the Flutter tool (`flutter run` or
  `flutter build ios`), not raw Xcode, so the Swift package is re-resolved; the `Package.resolved`
  files under `example/ios` then show the new version.
- `android/build.gradle` has `version = "1.0-SNAPSHOT"` at the top. That is the Gradle module
  version, not a Virtusize version; leave it.
- A dirty working tree is fine: `--commit` only commits the version files and the changelog.
