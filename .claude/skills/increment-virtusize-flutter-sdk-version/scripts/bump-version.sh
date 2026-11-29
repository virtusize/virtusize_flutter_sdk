#!/usr/bin/env bash
#
# Bump the Virtusize Flutter SDK (virtusize_flutter_sdk) version everywhere the tree pins it,
# and optionally move the native Android / iOS SDK pins in the same pass.
#
# Usage:
#   bump-version.sh                      # target = patch+1, or the newest "## X.Y.Z" in CHANGELOG.md
#                                        #          when the changelog is already ahead of the code
#   bump-version.sh --release 2.3.0      # target = 2.3.0 (explicit)
#   bump-version.sh --android 2.12.30    # also pin the native Android SDK (android/build.gradle)
#   bump-version.sh --ios 2.12.42        # also pin the native iOS SDK (ios podspec dependency)
#   bump-version.sh --dry-run            # print what would change, touch nothing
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
PODSPEC="ios/virtusize_flutter_sdk.podspec"
ANDROID_GRADLE="android/build.gradle"
CHANGELOG="CHANGELOG.md"
HEADING="##"           # changelog heading level
HEADING_SUFFIX=""
TODO_LINE="* TODO: describe the changes in this release."

RELEASE=""
NATIVE_ANDROID=""
NATIVE_IOS=""
DRY_RUN=false
while [[ $# -gt 0 ]]; do
    case "$1" in
        --release) RELEASE="${2:-}"; shift; [[ $# -gt 0 ]] && shift ;;
        --release=*) RELEASE="${1#--release=}"; shift ;;
        --android) NATIVE_ANDROID="${2:-}"; shift; [[ $# -gt 0 ]] && shift ;;
        --android=*) NATIVE_ANDROID="${1#--android=}"; shift ;;
        --ios) NATIVE_IOS="${2:-}"; shift; [[ $# -gt 0 ]] && shift ;;
        --ios=*) NATIVE_IOS="${1#--ios=}"; shift ;;
        --dry-run) DRY_RUN=true; shift ;;
        -h|--help) sed -n '2,17p' "$0"; exit 0 ;;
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

# ---- current version ----------------------------------------------------------------------------
CURRENT="$(sed -nE "s/^version: (${V})[[:space:]]*\$/\\1/p" "$PUBSPEC" | head -1)"
if [[ ! "$CURRENT" =~ $SEMVER_RE ]]; then
    echo "ERROR: could not read version from $PUBSPEC" >&2; exit 1
fi

# ---- changelog state ----------------------------------------------------------------------------
FIRST_HEADING="$(grep -m1 -E "^${HEADING} " "$CHANGELOG" || true)"
PENDING=false
if [[ "$FIRST_HEADING" =~ ^${HEADING}\ +Changes:?[[:space:]]*$ ]]; then PENDING=true; fi
CHANGELOG_TOP="$(grep -m1 -oE "^${HEADING} +${V}" "$CHANGELOG" | sed -E "s/^${HEADING} +//" || true)"

# ---- target version -----------------------------------------------------------------------------
if [[ -n "$RELEASE" ]]; then
    if [[ ! "$RELEASE" =~ $SEMVER_RE ]]; then
        echo "ERROR: --release must be X.Y.Z (got '$RELEASE')" >&2; exit 2
    fi
    TARGET="$RELEASE"; SOURCE="--release"
elif $PENDING; then
    TARGET="$(bump_patch "$CURRENT")"; SOURCE="patch bump, pending '${HEADING} Changes' section"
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
for nv in "$NATIVE_ANDROID" "$NATIVE_IOS"; do
    if [[ -n "$nv" && ! "$nv" =~ $SEMVER_RE ]]; then
        echo "ERROR: --android / --ios must be X.Y.Z (got '$nv')" >&2; exit 2
    fi
done
CUR_ANDROID="$(sed -nE "s/.*ext\\.virtusize_version = \"(${V})\".*/\\1/p" "$ANDROID_GRADLE" | head -1)"
CUR_IOS="$(sed -nE "s/.*s\\.dependency .Virtusize., .~> (${V}).*/\\1/p" "$PODSPEC" | head -1)"

echo "  current : $CURRENT   (version in pubspec.yaml)"
echo "  target  : $TARGET   (from $SOURCE)"
echo "  native  : Android ${CUR_ANDROID:-?}${NATIVE_ANDROID:+ -> $NATIVE_ANDROID}, iOS ${CUR_IOS:-?}${NATIVE_IOS:+ -> $NATIVE_IOS}"
$DRY_RUN && echo "  mode    : DRY RUN - nothing is written"
echo

# ---- 1) version pins ----------------------------------------------------------------------------
rewrite "$PUBSPEC"       "version"            '^version: '                            '[[:space:]]*$'
rewrite "$PODSPEC"       "s.version"          's\.version[[:space:]]*=[[:space:]]*.'    '.'
rewrite "README.md"      "install snippet"    'virtusize_flutter_sdk: \^'              ''
rewrite "README-JP.md"   "install snippet"    'virtusize_flutter_sdk: \^'              ''

# Native SDK pins (only when asked).
NATIVE_NOTE=""
if [[ -n "$NATIVE_ANDROID" ]]; then
    rewrite "$ANDROID_GRADLE" "native Android SDK" 'ext\.virtusize_version = "'         '"' "$NATIVE_ANDROID"
    NATIVE_NOTE="Android $NATIVE_ANDROID"
fi
if [[ -n "$NATIVE_IOS" ]]; then
    rewrite "$PODSPEC"   "native iOS SDK"     's\.dependency .Virtusize., .~> '         '' "$NATIVE_IOS"
    NATIVE_NOTE="${NATIVE_NOTE:+$NATIVE_NOTE & }iOS $NATIVE_IOS"
fi
[[ -n "$NATIVE_NOTE" ]] && NATIVE_NOTE="* Update native SDK support to $NATIVE_NOTE"

# example/pubspec.lock is git-ignored but, when present, keep its path-dependency entry in step.
LOCK="example/pubspec.lock"
if [[ -f "$LOCK" ]] && grep -qE '^  virtusize_flutter_sdk:' "$LOCK"; then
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

# ---- 2) changelog -------------------------------------------------------------------------------
PLACEHOLDER=false
TARGET_RE="${TARGET//./\\.}"
if grep -qE "^${HEADING} +${TARGET_RE}:?[[:space:]]*$" "$CHANGELOG"; then
    echo "  ok    ${HEADING} $TARGET already present   $CHANGELOG"
elif $PENDING; then
    echo "  set   '${FIRST_HEADING}' -> '${FIRST_HEADING/Changes/$TARGET}'   $CHANGELOG"
    if ! $DRY_RUN; then
        awk -v h="$HEADING" -v ver="$TARGET" '
            !done && index($0, h " ") == 1 { sub(/Changes/, ver); done = 1 }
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
