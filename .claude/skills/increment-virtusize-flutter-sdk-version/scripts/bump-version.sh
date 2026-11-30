#!/usr/bin/env bash
#
# Bump the Virtusize Flutter SDK (virtusize_flutter_sdk) version everywhere the tree pins it,
# and optionally move the native Android / iOS SDK pins in the same pass.
#
# Usage:
#   bump-version.sh                      # target = patch+1, or the newest "## X.Y.Z" in CHANGELOG.md
#                                        #          when the changelog is already ahead of the code
#   bump-version.sh --release 2.3.0      # target = 2.3.0 (explicit)
#   bump-version.sh --flutter            # same as no option: bump only the Flutter SDK's own version
#   bump-version.sh --flutter 2.3.0      # same as --release 2.3.0
#   bump-version.sh --android 2.12.30    # also pin the native Android SDK (android/build.gradle)
#   bump-version.sh --ios 2.12.42        # also pin the native iOS SDK (ios Package.swift dependency)
#   bump-version.sh --native-latest      # also pin both native SDKs to the newest published versions
#                                        #   (same as --android latest --ios latest)
#   bump-version.sh --pins-only          # no version bump: move both native pins to the newest
#                                        #   published versions and record it under the pending
#                                        #   "### Changes:" heading (takes --android / --ios too)
#   bump-version.sh --dry-run            # print what would change, touch nothing
#   bump-version.sh --commit             # after the bump: commit "Increment version: X.Y.Z" (version
#                                        #   files only), tag X.Y.Z, push branch + tag
#   bump-version.sh --commit --no-push   # same, but leave the commit and tag local
#   bump-version.sh --message           # print the release announcement for the current version
#   bump-version.sh --github-notes      # print the GitHub release notes for the current version
#
# Source of truth for the CURRENT version: `version:` in pubspec.yaml.
# Replacements are pattern based (not "old literal -> new literal"), so a pin that drifted to an
# older version is brought back in line too. Released CHANGELOG entries are never rewritten: a
# "## <target>" section is inserted when missing (pub.dev refuses to publish without one).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
cd "$REPO_ROOT"

SDK_NAME="virtusize_flutter_sdk"
PUBSPEC="pubspec.yaml"
# iOS is Swift Package Manager only: the native SDK pin lives in the plugin's Package.swift.
PACKAGE_SWIFT="ios/virtusize_flutter_sdk/Package.swift"
IOS_PIN_PRE='integration_ios\.git", from: "'
ANDROID_GRADLE="android/build.gradle"
CHANGELOG="CHANGELOG.md"
HEADING="##"           # changelog heading level
HEADING_SUFFIX=""
TODO_LINE="* TODO: describe the changes in this release."

RELEASE=""
NATIVE_ANDROID=""
NATIVE_IOS=""
DRY_RUN=false
PINS_ONLY=false
COMMIT=false
MESSAGE=false
GITHUB_NOTES=false
PUSH=true
while [[ $# -gt 0 ]]; do
    case "$1" in
        --release) RELEASE="${2:-}"; shift; [[ $# -gt 0 ]] && shift ;;
        --release=*) RELEASE="${1#--release=}"; shift ;;
        # --flutter [X.Y.Z]: the Flutter SDK's own version. The value is optional (patch+1 without it).
        --flutter) shift
            if [[ $# -gt 0 && "$1" =~ ^v?[0-9]+\.[0-9]+\.[0-9]+$ ]]; then RELEASE="$1"; shift; fi ;;
        --flutter=*) RELEASE="${1#--flutter=}"; shift ;;
        --native-latest|--latest-native) NATIVE_ANDROID="latest"; NATIVE_IOS="latest"; shift ;;
        --android) NATIVE_ANDROID="${2:-}"; shift; [[ $# -gt 0 ]] && shift ;;
        --android=*) NATIVE_ANDROID="${1#--android=}"; shift ;;
        --ios) NATIVE_IOS="${2:-}"; shift; [[ $# -gt 0 ]] && shift ;;
        --ios=*) NATIVE_IOS="${1#--ios=}"; shift ;;
        --pins-only) PINS_ONLY=true; shift ;;
        --dry-run) DRY_RUN=true; shift ;;
        --commit) COMMIT=true; shift ;;
        --no-push) PUSH=false; shift ;;
        --message) MESSAGE=true; shift ;;
        --github-notes) GITHUB_NOTES=true; shift ;;
        -h|--help) sed -n '2,29p' "$0"; exit 0 ;;
        *) echo "ERROR: unknown argument '$1'" >&2; exit 2 ;;
    esac
done
RELEASE="${RELEASE#v}"
NATIVE_ANDROID="${NATIVE_ANDROID#v}"
NATIVE_IOS="${NATIVE_IOS#v}"

V='[0-9]+\.[0-9]+\.[0-9]+'
SEMVER_RE="^${V}\$"
TMP="$(mktemp)"; trap 'rm -f "$TMP"' EXIT

# ---- helpers ------------------------------------------------------------------------------------
# echo -1 / 0 / 1 for a <, ==, > b
vercmp() {
    local IFS=.; local -a a=($1) b=($2)
    for i in 0 1 2; do
        if (( ${a[i]} < ${b[i]} )); then echo -1; return; fi
        if (( ${a[i]} > ${b[i]} )); then echo 1; return; fi
    done
    echo 0
}
bump_patch() { local IFS=.; local -a v=($1); echo "${v[0]}.${v[1]}.$(( v[2] + 1 ))"; }

# sed/awk always end the output with a newline; drop it again when <file> has none, so the diff
# stays limited to the version lines.
keep_eof() { if [[ -n "$(tail -c1 "$1")" ]]; then perl -pi -e 'chomp if eof' "$TMP"; fi; }

MANAGED=()
CHANGED=0
WARNINGS=0
# rewrite <file> <what> <ERE before the version> <ERE after the version> [new version]
# PRE/POST must not contain capture groups or '#'.
rewrite() {
    local f="$1" what="$2" pre="$3" post="$4" new="${5:-$TARGET}" n
    MANAGED+=("$f")
    if $COMMIT; then return; fi   # commit mode only collects the file list
    if [[ ! -f "$f" ]]; then echo "  WARN  missing file            $f"; WARNINGS=$((WARNINGS + 1)); return; fi
    if ! grep -qE "${pre}${V}${post}" "$f"; then
        echo "  WARN  pattern not found       $f ($what)"; WARNINGS=$((WARNINGS + 1)); return
    fi
    sed -E "s#(${pre})${V}(${post})#\\1${new}\\2#g" "$f" > "$TMP"; keep_eof "$f"
    n="$(diff "$f" "$TMP" | grep -c '^>' || true)"
    if [[ "$n" == "0" ]]; then echo "  ok    already $new          $f ($what)"; return; fi
    echo "  set   $n line(s) -> $new    $f ($what)"
    if ! $DRY_RUN; then cat "$TMP" > "$f"; CHANGED=$((CHANGED + 1)); fi
}

# ---- release commit: commit + tag + push an already bumped tree ------------------------------------
# Uses: CURRENT, SDK_NAME, HEADING, RELEASE_FILES (paths that may go into the commit),
#       RELEASE_CHANGELOGS (must each have a filled-in section for the version), DRY_RUN, PUSH.
die() { echo "ERROR: $*" >&2; exit 1; }
release_commit() {
    local version="$CURRENT" msg="Increment version: $CURRENT" branch remote f cl section
    local -a files=()
    local do_commit=true do_tag=true

    branch="$(git branch --show-current)"
    [[ -n "$branch" ]] || die "detached HEAD - check out a branch first."
    remote="$(git config "branch.$branch.remote" || true)"
    if [[ -z "$remote" ]]; then
        if git remote | grep -qx origin; then remote="origin"
        elif [[ "$(git remote | wc -l | tr -d ' ')" == "1" ]]; then remote="$(git remote)"
        else die "cannot tell which remote to push to - set an upstream for '$branch'."; fi
    fi

    # Release notes must be written: a section for the version, without the TODO placeholder.
    for cl in "${RELEASE_CHANGELOGS[@]}"; do
        [[ -f "$cl" ]] || continue
        section="$(awk -v h="$HEADING" -v ver="$version" '
            index($0, h " ") == 1 { t = $0; sub("^" h " +", "", t); sub(/:?[ \t]*$/, "", t); insec = (t == ver) }
            insec' "$cl")"
        [[ -n "$section" ]] || die "$cl has no '$HEADING $version' section - run the bump first."
        if printf '%s\n' "$section" | grep -q 'TODO'; then
            die "$cl still has a TODO under '$HEADING $version' - write the release notes first."
        fi
    done

    # Only the version files go into the commit; anything else that is modified or staged stays put.
    for f in "${RELEASE_FILES[@]}"; do
        git ls-files --error-unmatch -- "$f" >/dev/null 2>&1 || continue
        git diff --quiet HEAD -- "$f" && continue
        case " ${files[*]-} " in *" $f "*) continue ;; esac
        files+=("$f")
    done
    if (( ${#files[@]} == 0 )); then
        # Nothing to commit: fine when re-running after a failed tag/push, otherwise a mistake.
        [[ "$(git log -1 --format=%s)" == "$msg" ]] \
            || die "no version changes to commit and HEAD is not '$msg' - run the bump first."
        do_commit=false
    fi
    if git rev-parse -q --verify "refs/tags/$version" >/dev/null 2>&1; then
        $do_commit && die "tag $version already exists but the tree has uncommitted version changes."
        [[ "$(git rev-parse "$version^{commit}")" == "$(git rev-parse HEAD)" ]] \
            || die "tag $version already exists and does not point at HEAD."
        do_tag=false
    fi

    echo "$SDK_NAME release commit"
    echo "  version : $version"
    if $do_commit; then
        echo "  commit  : \"$msg\" on $branch, ${#files[@]} file(s):"
        printf '              %s\n' "${files[@]}"
    else
        echo "  commit  : already made ($(git rev-parse --short HEAD))"
    fi
    if $do_tag; then echo "  tag     : $version (annotated)"; else echo "  tag     : $version already at HEAD"; fi
    if $PUSH; then echo "  push    : $remote $branch + tag $version"; else echo "  push    : skipped (--no-push)"; fi
    if $DRY_RUN; then echo; echo "Dry run complete. Re-run without --dry-run to commit, tag and push."; return; fi
    echo

    if $do_commit; then git commit -q -m "$msg" -- "${files[@]}"; echo "Committed $(git rev-parse --short HEAD) \"$msg\""; fi
    if $do_tag; then git tag -a "$version" -m "$version"; echo "Tagged $version"; fi
    if $PUSH; then
        git push --atomic "$remote" "$branch" "refs/tags/$version" \
            || die "push failed - commit and tag exist locally; fix the cause and re-run with --commit."
        echo "Pushed $branch and tag $version to $remote"
    fi
}

# ---- release message: the announcement text for the current version --------------------------------
# Prints the "Release Updates" message built from the version's changelog section ($1 = changelog).
# Uses: CURRENT, SDK_NAME, HEADING.
release_message() {
    local cl="$1" body
    body="$(awk -v h="$HEADING" -v ver="$CURRENT" '
        index($0, h " ") == 1 { t = $0; sub("^" h " +", "", t); sub(/:?[ \t]*$/, "", t); insec = (t == ver); next }
        insec { sub(/^[-*] +/, ""); sub(/^#+ +/, ""); print }' "$cl" | sed -e :a -e '/^\n*$/{$d;N;ba' -e '}')"
    [[ -n "$body" ]] || die "$cl has no '$HEADING $CURRENT' section - run the bump first."
    if printf '%s\n' "$body" | grep -q 'TODO'; then
        die "$cl still has a TODO under '$HEADING $CURRENT' - write the release notes first."
    fi
    echo "Release Updates:"
    echo
    echo "New $SDK_NAME $CURRENT released."
    echo
    echo "Changes:"
    echo
    printf '%s\n' "$body" | sed '/./,$!d'
    echo
    echo
    echo "Sample apps updated and distributed to Google Play Store and Apple Test Flight"
}

# ---- GitHub release notes: the body for the GitHub release of the current version -------------------
# Prints "## What's Changed", the version's changelog section as written ($1 = changelog), and the
# "Full Changelog" compare link from the previous version tag to this one.
# Uses: CURRENT, HEADING.
github_notes() {
    local cl="$1" body remote url prev
    body="$(awk -v h="$HEADING" -v ver="$CURRENT" '
        index($0, h " ") == 1 { t = $0; sub("^" h " +", "", t); sub(/:?[ \t]*$/, "", t); insec = (t == ver); next }
        insec' "$cl" | sed -e :a -e '/^\n*$/{$d;N;ba' -e '}')"
    [[ -n "$body" ]] || die "$cl has no '$HEADING $CURRENT' section - run the bump first."
    if printf '%s\n' "$body" | grep -q 'TODO'; then
        die "$cl still has a TODO under '$HEADING $CURRENT' - write the release notes first."
    fi
    echo "## What's Changed"
    echo
    printf '%s\n' "$body" | sed '/./,$!d'

    # Compare link: newest X.Y.Z tag below the current version ... the current version.
    if git remote | grep -qx origin; then remote="origin"; else remote="$(git remote | head -1)"; fi
    url="$(git remote get-url "$remote" 2>/dev/null || true)"
    url="${url%.git}"
    url="$(printf '%s' "$url" | sed -E 's#^(git@|ssh://git@)github\.com[:/]#https://github.com/#')"
    prev="$(git tag -l | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' | grep -vx "$CURRENT" \
        | { cat; echo "$CURRENT"; } | sort -t. -k1,1n -k2,2n -k3,3n | grep -B1 -x "$CURRENT" | head -1)"
    if [[ "$url" == https://github.com/* && -n "$prev" && "$prev" != "$CURRENT" ]]; then
        echo
        echo "**Full Changelog**: $url/compare/$prev...$CURRENT"
    fi
}

# ---- newest published native SDK versions ------------------------------------------------------------
# Only published versions can be pinned: Maven Central for Android, the pushed git tags for iOS.
MAVEN_METADATA_URL="https://repo1.maven.org/maven2/com/virtusize/android/virtusize/maven-metadata.xml"
IOS_SDK_REPO_URL="https://github.com/virtusize/integration_ios.git"
newest_of() { grep -oE "$V" | sort -t. -k1,1n -k2,2n -k3,3n | tail -1; }
latest_android() {
    curl -fsS --max-time 30 "$MAVEN_METADATA_URL" | grep -oE "<version>${V}</version>" | newest_of
}
latest_ios() {
    # Swift Package Manager resolves git tags, so the newest X.Y.Z tag is the newest usable version.
    git ls-remote --tags --refs "$IOS_SDK_REPO_URL" | grep -oE "refs/tags/v?${V}\$" | newest_of
}

# ---- current version ----------------------------------------------------------------------------
CURRENT="$(sed -nE "s/^version: (${V})[[:space:]]*\$/\\1/p" "$PUBSPEC" | head -1)"
if [[ ! "$CURRENT" =~ $SEMVER_RE ]]; then
    echo "ERROR: could not read version from $PUBSPEC" >&2; exit 1
fi

# ---- changelog state ----------------------------------------------------------------------------
# Pending notes: the topmost section heading is "## Changes" / "### Changes" (optional colon).
FIRST_HEADING="$(grep -m1 -E '^#{2,3} ' "$CHANGELOG" || true)"
PENDING=false
PENDING_RE='^#{2,3}\ +[Cc]hanges(:?)[[:space:]]*$'
NEW_HEADING=""
if [[ "$FIRST_HEADING" =~ $PENDING_RE ]]; then PENDING=true; PENDING_COLON="${BASH_REMATCH[1]}"; fi
CHANGELOG_TOP="$(grep -m1 -oE "^${HEADING} +${V}" "$CHANGELOG" | sed -E "s/^${HEADING} +//" || true)"

# ---- target version -----------------------------------------------------------------------------
if $GITHUB_NOTES; then
    github_notes "$CHANGELOG"
    exit 0
fi

if $MESSAGE; then
    release_message "$CHANGELOG"
    exit 0
fi

# ---- pins only: move the native SDK pins, no version bump -------------------------------------------
# The Flutter SDK's own version stays as it is. The upgrade is recorded as one line under the
# pending "Changes" heading (created on top when there is none); the next bump turns that heading
# into the version.
if $PINS_ONLY; then
    if $COMMIT; then echo "ERROR: --pins-only does not commit; do not combine it with --commit." >&2; exit 2; fi
    if [[ -n "$RELEASE" ]]; then echo "ERROR: --pins-only does not change the Flutter SDK version; do not combine it with --release / --flutter X.Y.Z." >&2; exit 2; fi
    [[ -n "$NATIVE_ANDROID" ]] || NATIVE_ANDROID="latest"
    [[ -n "$NATIVE_IOS" ]] || NATIVE_IOS="latest"
    CUR_ANDROID="$(sed -nE "s/.*ext\\.virtusize_version = \"(${V})\".*/\\1/p" "$ANDROID_GRADLE" | head -1)"
    CUR_IOS="$(sed -nE "s/.*${IOS_PIN_PRE}(${V})\".*/\\1/p" "$PACKAGE_SWIFT" | head -1)"
    if [[ "$NATIVE_ANDROID" == latest ]]; then
        NATIVE_ANDROID="$(latest_android || true)"
        [[ "$NATIVE_ANDROID" =~ $SEMVER_RE ]] || { echo "ERROR: could not read the latest Android SDK version from Maven Central ($MAVEN_METADATA_URL). Pass --android X.Y.Z instead." >&2; exit 1; }
    fi
    if [[ "$NATIVE_IOS" == latest ]]; then
        NATIVE_IOS="$(latest_ios || true)"
        [[ "$NATIVE_IOS" =~ $SEMVER_RE ]] || { echo "ERROR: could not read the latest iOS SDK tag from $IOS_SDK_REPO_URL. Pass --ios X.Y.Z instead." >&2; exit 1; }
    fi
    for nv in "$NATIVE_ANDROID" "$NATIVE_IOS"; do
        [[ "$nv" =~ $SEMVER_RE ]] || { echo "ERROR: --android / --ios must be X.Y.Z or 'latest' (got '$nv')" >&2; exit 2; }
    done
    INFO=""
    if [[ "$NATIVE_ANDROID" == "$CUR_ANDROID" ]]; then INFO="Android $CUR_ANDROID is already there"; NATIVE_ANDROID=""; fi
    if [[ "$NATIVE_IOS" == "$CUR_IOS" ]]; then INFO="${INFO:+$INFO; }iOS $CUR_IOS is already there"; NATIVE_IOS=""; fi

    echo "$SDK_NAME native SDK upgrade"
    echo "  version : $CURRENT   (unchanged)"
    echo "  native  : Android ${CUR_ANDROID:-?}${NATIVE_ANDROID:+ -> $NATIVE_ANDROID}, iOS ${CUR_IOS:-?}${NATIVE_IOS:+ -> $NATIVE_IOS}"
    [[ -z "$INFO" ]] || echo "            ($INFO)"
    $DRY_RUN && echo "  mode    : DRY RUN - nothing is written"
    echo
    if [[ -z "$NATIVE_ANDROID$NATIVE_IOS" ]]; then echo "Nothing to upgrade."; exit 0; fi

    TARGET="$CURRENT"
    NATIVE_NOTE=""
    if [[ -n "$NATIVE_ANDROID" ]]; then
        rewrite "$ANDROID_GRADLE" "native Android SDK" 'ext\.virtusize_version = "'     '"' "$NATIVE_ANDROID"
        NATIVE_NOTE="Android $NATIVE_ANDROID"
    fi
    if [[ -n "$NATIVE_IOS" ]]; then
        rewrite "$PACKAGE_SWIFT" "native iOS SDK" "$IOS_PIN_PRE"                      '"' "$NATIVE_IOS"
        NATIVE_NOTE="${NATIVE_NOTE:+$NATIVE_NOTE & }iOS $NATIVE_IOS"
    fi
    NATIVE_NOTE="* Update native SDK support to $NATIVE_NOTE"

    if $PENDING; then
        echo "  add   '$NATIVE_NOTE' under '${FIRST_HEADING}'   $CHANGELOG"
    else
        echo "  add   '### Changes:' with '$NATIVE_NOTE'   $CHANGELOG"
    fi
    if ! $DRY_RUN; then
        if $PENDING; then
            # Last line of the pending section; an earlier native-support line there is replaced.
            awk -v note="$NATIVE_NOTE" '
                state == 0 && /^###? +[Cc]hanges:?[ \t]*$/ { print; state = 1; next }
                state == 1 && /^###? / { if (!put) print note; print ""; state = 2; print; next }
                state == 1 && /^\* Update native SDK support to / { if (!put) print note; put = 1; next }
                state == 1 && /^[ \t]*$/ { blank++; next }
                state == 1 { for (i = 0; i < blank; i++) print ""; blank = 0; print; next }
                { print }
                END { if (state == 1 && !put) print note }
            ' "$CHANGELOG" > "$TMP"
        else
            awk -v note="$NATIVE_NOTE" '
                !done && /^###? / { print "### Changes:"; print note; print ""; done = 1 }
                { print }
                END { if (!done) { print ""; print "### Changes:"; print note } }
            ' "$CHANGELOG" > "$TMP"
        fi
        keep_eof "$CHANGELOG"; cat "$TMP" > "$CHANGELOG"
    fi
    echo
    if $DRY_RUN; then echo "Dry run complete. Re-run without --dry-run to apply."
    else echo "Done: native pins moved, version still $CURRENT. The next version bump releases them."; fi
    exit 0
fi

if $COMMIT; then
    if [[ -n "$RELEASE" ]]; then echo "ERROR: --commit works on the already bumped tree; do not combine it with --release / --flutter X.Y.Z." >&2; exit 2; fi
    if [[ -n "$NATIVE_ANDROID$NATIVE_IOS" ]]; then echo "ERROR: --commit works on the already bumped tree; do not combine it with --android / --ios." >&2; exit 2; fi
    TARGET="$CURRENT"
else
    if [[ -n "$RELEASE" ]]; then
        if [[ ! "$RELEASE" =~ $SEMVER_RE ]]; then
            echo "ERROR: --release / --flutter must be X.Y.Z (got '$RELEASE')" >&2; exit 2
        fi
        TARGET="$RELEASE"; SOURCE="--release"
    elif $PENDING; then
        TARGET="$(bump_patch "$CURRENT")"; SOURCE="patch bump, pending '${FIRST_HEADING}' section"
    else
        case "$(vercmp "${CHANGELOG_TOP:-0.0.0}" "$CURRENT")" in
            1)  TARGET="$CHANGELOG_TOP"; SOURCE="newest $CHANGELOG entry" ;;
            0)  TARGET="$(bump_patch "$CURRENT")"; SOURCE="patch bump, $CHANGELOG top == current" ;;
            *)  echo "ERROR: newest $CHANGELOG entry (${CHANGELOG_TOP:-none}) is older than the code ($CURRENT)." >&2
                echo "       Fix the changelog or pass --release X.Y.Z." >&2; exit 1 ;;
        esac
    fi

    if [[ "$(vercmp "$TARGET" "$CURRENT")" != "1" ]]; then
        echo "ERROR: target $TARGET is not newer than current $CURRENT." >&2; exit 1
    fi
    if git rev-parse -q --verify "refs/tags/$TARGET" >/dev/null 2>&1 || git rev-parse -q --verify "refs/tags/v$TARGET" >/dev/null 2>&1; then
        echo "ERROR: a git tag for $TARGET already exists; pick another version." >&2; exit 1
    fi

    echo "$SDK_NAME version bump"
    CUR_ANDROID="$(sed -nE "s/.*ext\\.virtusize_version = \"(${V})\".*/\\1/p" "$ANDROID_GRADLE" | head -1)"
    CUR_IOS="$(sed -nE "s/.*${IOS_PIN_PRE}(${V})\".*/\\1/p" "$PACKAGE_SWIFT" | head -1)"

    # "latest" -> newest published version; dropped again when the pin is already there.
    LATEST_INFO=""
    if [[ "$NATIVE_ANDROID" == latest ]]; then
        NATIVE_ANDROID="$(latest_android || true)"
        [[ "$NATIVE_ANDROID" =~ $SEMVER_RE ]] || { echo "ERROR: could not read the latest Android SDK version from Maven Central ($MAVEN_METADATA_URL). Pass --android X.Y.Z instead." >&2; exit 1; }
        if [[ "$NATIVE_ANDROID" == "$CUR_ANDROID" ]]; then LATEST_INFO="Android $CUR_ANDROID is already the latest"; NATIVE_ANDROID=""; fi
    fi
    if [[ "$NATIVE_IOS" == latest ]]; then
        NATIVE_IOS="$(latest_ios || true)"
        [[ "$NATIVE_IOS" =~ $SEMVER_RE ]] || { echo "ERROR: could not read the latest iOS SDK tag from $IOS_SDK_REPO_URL. Pass --ios X.Y.Z instead." >&2; exit 1; }
        if [[ "$NATIVE_IOS" == "$CUR_IOS" ]]; then LATEST_INFO="${LATEST_INFO:+$LATEST_INFO; }iOS $CUR_IOS is already the latest"; NATIVE_IOS=""; fi
    fi
    for nv in "$NATIVE_ANDROID" "$NATIVE_IOS"; do
        if [[ -n "$nv" && ! "$nv" =~ $SEMVER_RE ]]; then
            echo "ERROR: --android / --ios must be X.Y.Z or 'latest' (got '$nv')" >&2; exit 2
        fi
    done

    echo "  current : $CURRENT   (version in pubspec.yaml)"
    echo "  target  : $TARGET   (from $SOURCE)"
    echo "  native  : Android ${CUR_ANDROID:-?}${NATIVE_ANDROID:+ -> $NATIVE_ANDROID}, iOS ${CUR_IOS:-?}${NATIVE_IOS:+ -> $NATIVE_IOS}"
    [[ -z "$LATEST_INFO" ]] || echo "            ($LATEST_INFO)"
    $DRY_RUN && echo "  mode    : DRY RUN - nothing is written"
    echo
fi

# ---- 1) version pins ----------------------------------------------------------------------------
rewrite "$PUBSPEC"       "version"            '^version: '                            '[[:space:]]*$'
rewrite "README.md"      "install snippet"    'virtusize_flutter_sdk: \^'              ''
rewrite "README-JP.md"   "install snippet"    'virtusize_flutter_sdk: \^'              ''

# Native SDK pins (only when asked).
NATIVE_NOTE=""
if [[ -n "$NATIVE_ANDROID" ]]; then
    rewrite "$ANDROID_GRADLE" "native Android SDK" 'ext\.virtusize_version = "'         '"' "$NATIVE_ANDROID"
    NATIVE_NOTE="Android $NATIVE_ANDROID"
fi
if [[ -n "$NATIVE_IOS" ]]; then
    rewrite "$PACKAGE_SWIFT" "native iOS SDK" "$IOS_PIN_PRE"                          '"' "$NATIVE_IOS"
    NATIVE_NOTE="${NATIVE_NOTE:+$NATIVE_NOTE & }iOS $NATIVE_IOS"
fi
[[ -n "$NATIVE_NOTE" ]] && NATIVE_NOTE="* Update native SDK support to $NATIVE_NOTE"

# example/pubspec.lock is git-ignored but, when present, keep its path-dependency entry in step.
LOCK="example/pubspec.lock"
if ! $COMMIT && [[ -f "$LOCK" ]] && grep -qE '^  virtusize_flutter_sdk:' "$LOCK"; then
    awk -v ver="$TARGET" '
        /^  virtusize_flutter_sdk:/ { f = 1; print; next }
        f && /^  [^ ]/ { f = 0 }
        f && /^    version:/ { sub(/version: ".*"/, "version: \"" ver "\"") }
        { print }
    ' "$LOCK" > "$TMP"; keep_eof "$LOCK"
    if ! diff -q "$LOCK" "$TMP" >/dev/null; then
        echo "  set   lock entry -> $TARGET    $LOCK (virtusize_flutter_sdk block only, git-ignored)"
        if ! $DRY_RUN; then cat "$TMP" > "$LOCK"; fi
    fi
fi

if $COMMIT; then
    # The native pin files are only rewritten with --android / --ios, but a changed pin belongs in the commit.
    RELEASE_FILES=("${MANAGED[@]}" "$ANDROID_GRADLE" "$PACKAGE_SWIFT" "$CHANGELOG")
    RELEASE_CHANGELOGS=("$CHANGELOG")
    release_commit
    echo
    echo "==== Release message ===="
    release_message "$CHANGELOG"
    echo
    echo "==== GitHub release notes ===="
    github_notes "$CHANGELOG"
    exit 0
fi

# ---- 2) changelog -------------------------------------------------------------------------------
PLACEHOLDER=false
TARGET_RE="${TARGET//./\\.}"
if grep -qE "^${HEADING} +${TARGET_RE}:?[[:space:]]*$" "$CHANGELOG"; then
    echo "  ok    ${HEADING} $TARGET already present   $CHANGELOG"
elif $PENDING; then
    NEW_HEADING="${HEADING} ${TARGET}${HEADING_SUFFIX}"
    echo "  set   '${FIRST_HEADING}' -> '${NEW_HEADING}'   $CHANGELOG"
    if ! $DRY_RUN; then
        awk -v new="$NEW_HEADING" '
            !done && /^###? +[Cc]hanges:?[ \t]*$/ { print new; done = 1; next }
            { print }
        ' "$CHANGELOG" > "$TMP" && keep_eof "$CHANGELOG" && cat "$TMP" > "$CHANGELOG"; CHANGED=$((CHANGED + 1))
    fi
else
    if [[ -n "$NATIVE_NOTE" ]]; then
        TODO_LINE="$NATIVE_NOTE"
        echo "  add   ${HEADING} ${TARGET} with '$NATIVE_NOTE'   $CHANGELOG"
    else
        echo "  add   ${HEADING} ${TARGET} (TODO placeholder)   $CHANGELOG"
        PLACEHOLDER=true
    fi
    NATIVE_NOTE=""
    if ! $DRY_RUN; then
        awk -v h="$HEADING" -v ver="$TARGET" -v sfx="$HEADING_SUFFIX" -v todo="$TODO_LINE" '
            !done && $0 ~ "^" h " +[0-9]+\\.[0-9]+\\.[0-9]+" { print h " " ver sfx; print todo; print ""; done = 1 }
            { print }
            END { if (!done) { print ""; print h " " ver sfx; print todo } }
        ' "$CHANGELOG" > "$TMP" && keep_eof "$CHANGELOG" && cat "$TMP" > "$CHANGELOG"; CHANGED=$((CHANGED + 1))
    fi
fi

# ---- 3) leftovers: tracked files still mentioning the old version ----------------------------------
echo
echo "Leftover '$CURRENT' in tracked files (outside $CHANGELOG):"
LEFT="$(git grep -nIF -e "$CURRENT" -- . ":!$CHANGELOG" 2>/dev/null || true)"
if $DRY_RUN; then
    # Files handled above are expected to still contain it in a dry run; show only the others.
    for f in "${MANAGED[@]}"; do LEFT="$(printf '%s\n' "$LEFT" | grep -vF "${f}:" || true)"; done
fi
if [[ -n "$LEFT" ]]; then
    printf '%s\n' "$LEFT" | sed 's/^/  ! /'
    echo "  ^ not handled by this script - review by hand; if it is the SDK version, add a rewrite line."
else
    echo "  none"
fi

echo
(( WARNINGS )) && echo "WARNING: $WARNINGS pin(s) could not be updated - see WARN lines above."
if $DRY_RUN; then
    echo "Dry run complete. Re-run without --dry-run to apply $CURRENT -> $TARGET."
else
    echo "Done: $CURRENT -> $TARGET in $CHANGED file(s)."
    $PLACEHOLDER && echo "A TODO placeholder was inserted into $CHANGELOG - replace it with the release notes."
    [[ -n "$NATIVE_NOTE" ]] && echo "The ${HEADING} $TARGET section already existed - add this line to it by hand: $NATIVE_NOTE"
    echo "Previous tag for release notes: $(git describe --tags --abbrev=0 2>/dev/null || echo '<none>')"
fi
exit 0
