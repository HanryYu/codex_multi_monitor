#!/bin/bash
set -euo pipefail

usage() {
    cat <<'EOF'
Usage: ./scripts/release.sh <version> [options]

Examples:
  ./scripts/release.sh 0.7.7
  ./scripts/release.sh v0.7.7 --resume
  ./scripts/release.sh 0.7.7 --skip-homebrew

Options:
  --resume         Continue an existing tag/release after an interrupted run
  --dry-run        Run all preflight checks without pushing main or a tag
  --skip-checks    Skip Swift build and focused regression tests
  --skip-homebrew  Do not update the HanryYu/tap casks
  -h, --help       Show this help
EOF
}

VERSION=""
RESUME=false
DRY_RUN=false
SKIP_CHECKS=false
SKIP_HOMEBREW=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        --resume)
            RESUME=true
            ;;
        --dry-run)
            DRY_RUN=true
            ;;
        --skip-checks)
            SKIP_CHECKS=true
            ;;
        --skip-homebrew)
            SKIP_HOMEBREW=true
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        -* )
            echo "Unknown option: $1" >&2
            usage >&2
            exit 2
            ;;
        *)
            if [[ -n "$VERSION" ]]; then
                echo "Only one version may be provided" >&2
                exit 2
            fi
            VERSION="${1#v}"
            ;;
    esac
    shift
done

if [[ -z "$VERSION" ]]; then
    usage >&2
    exit 2
fi
if [[ ! "$VERSION" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
    echo "Version must use x.y.z format without leading zeroes: $VERSION" >&2
    exit 2
fi
if [[ "$RESUME" == true && "$DRY_RUN" == true ]]; then
    echo "--resume and --dry-run cannot be combined" >&2
    exit 2
fi

TAG="v$VERSION"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
DOWNLOADS_DIR="${DOWNLOADS_DIR:-$HOME/Downloads}"
WORKFLOW_NAME="${RELEASE_WORKFLOW_NAME:-Release}"
TAP_NAME="${HOMEBREW_TAP_NAME:-HanryYu/tap}"
TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/codexmonitor-release.XXXXXX")"
MOUNT_POINT="$TMP_ROOT/mount"
MOUNTED=false
TAP_SOURCE_REPO=""
TAP_WORK_REPO="$TMP_ROOT/homebrew-tap"
CASK_FILES=()

cleanup() {
    if [[ "$MOUNTED" == true ]]; then
        hdiutil detach "$MOUNT_POINT" >/dev/null 2>&1 || true
    fi
    rm -rf "$TMP_ROOT"
}
trap cleanup EXIT

require_command() {
    if ! command -v "$1" >/dev/null 2>&1; then
        echo "Required command not found: $1" >&2
        exit 1
    fi
}

semver_is_greater() {
    local candidate="$1"
    local baseline="$2"
    local candidate_major candidate_minor candidate_patch
    local baseline_major baseline_minor baseline_patch
    IFS=. read -r candidate_major candidate_minor candidate_patch <<< "$candidate"
    IFS=. read -r baseline_major baseline_minor baseline_patch <<< "$baseline"

    if (( candidate_major != baseline_major )); then
        (( candidate_major > baseline_major ))
    elif (( candidate_minor != baseline_minor )); then
        (( candidate_minor > baseline_minor ))
    else
        (( candidate_patch > baseline_patch ))
    fi
}

find_release_run() {
    gh run list \
        --workflow "$WORKFLOW_NAME" \
        --event push \
        --limit 50 \
        --json databaseId,headBranch,headSha \
        --jq ".[] | select(.headBranch == \"$TAG\" and .headSha == \"$TARGET_SHA\") | .databaseId" \
        | sed -n '1p'
}

preflight_homebrew() {
    if [[ "$SKIP_HOMEBREW" == true ]]; then
        return
    fi

    require_command brew
    require_command ruby
    TAP_SOURCE_REPO="${HOMEBREW_TAP_REPO:-$(brew --repo "$TAP_NAME")}"
    if [[ -z "$TAP_SOURCE_REPO" || ! -d "$TAP_SOURCE_REPO/.git" ]]; then
        echo "Homebrew tap repository is unavailable: $TAP_NAME" >&2
        exit 1
    fi

    local tap_remote_url
    tap_remote_url="$(git -C "$TAP_SOURCE_REPO" remote get-url origin)"
    git clone --quiet --branch main --single-branch "$tap_remote_url" "$TAP_WORK_REPO"
    git -C "$TAP_WORK_REPO" config user.name "${RELEASE_GIT_USER_NAME:-CodexMonitor Release Bot}"
    git -C "$TAP_WORK_REPO" config user.email "${RELEASE_GIT_USER_EMAIL:-release@codexmonitor.local}"

    CASK_FILES=(
        "$TAP_WORK_REPO/Casks/codex-multi-monitor.rb"
        "$TAP_WORK_REPO/Casks/codexmonitor.rb"
    )
    for cask_file in "${CASK_FILES[@]}"; do
        if [[ ! -f "$cask_file" ]]; then
            echo "Missing cask file: $cask_file" >&2
            exit 1
        fi
    done

    git -C "$TAP_WORK_REPO" diff --quiet
}

for command in git gh swift xcrun hdiutil codesign shasum plutil spctl; do
    require_command "$command"
done

cd "$PROJECT_DIR"

if [[ "$(git branch --show-current)" != "main" ]]; then
    echo "Release must run from main" >&2
    exit 1
fi
if [[ -n "$(git status --porcelain)" ]]; then
    echo "Working tree must be clean before release" >&2
    git status --short >&2
    exit 1
fi
echo "==> Syncing main and tags"
git fetch origin main --tags
CURRENT_MAIN_SHA="$(git rev-parse HEAD)"
read -r ahead behind < <(git rev-list --left-right --count HEAD...origin/main)
LATEST_TAG="$(git tag --list 'v[0-9]*.[0-9]*.[0-9]*' --sort=-version:refname | sed -n '1p')"
LATEST_VERSION="${LATEST_TAG#v}"
LOCAL_TAG_SHA="$(git rev-list -n 1 "$TAG" 2>/dev/null || true)"
REMOTE_TAG_SHA="$(git ls-remote --tags origin "refs/tags/$TAG^{}" | awk '{print $1}')"
if [[ -z "$REMOTE_TAG_SHA" ]]; then
    REMOTE_TAG_SHA="$(git ls-remote --tags origin "refs/tags/$TAG" | awk '{print $1}')"
fi

TAG_NEEDS_PUSH=false
if [[ "$RESUME" == true ]]; then
    if [[ -z "$LOCAL_TAG_SHA" && -z "$REMOTE_TAG_SHA" ]]; then
        echo "--resume requires an existing local or remote tag: $TAG" >&2
        exit 1
    fi
    if [[ -n "$LOCAL_TAG_SHA" && -n "$REMOTE_TAG_SHA" && "$LOCAL_TAG_SHA" != "$REMOTE_TAG_SHA" ]]; then
        echo "Local and remote $TAG point to different commits" >&2
        exit 1
    fi
    TARGET_SHA="${REMOTE_TAG_SHA:-$LOCAL_TAG_SHA}"
    if [[ -z "$LOCAL_TAG_SHA" ]]; then
        git fetch origin "refs/tags/$TAG:refs/tags/$TAG"
        LOCAL_TAG_SHA="$(git rev-list -n 1 "$TAG")"
    fi
    if [[ "$LOCAL_TAG_SHA" != "$TARGET_SHA" ]]; then
        echo "Local $TAG does not resolve to the expected commit" >&2
        exit 1
    fi
    if [[ -z "$REMOTE_TAG_SHA" ]]; then
        TAG_NEEDS_PUSH=true
    fi
    TAG_RELEASE_NOTES_FIRST_LINE="$(git show "$TARGET_SHA:RELEASE_NOTES.md" | sed -n '1p')"
    if [[ "$TAG_RELEASE_NOTES_FIRST_LINE" != "# CodexMonitor $VERSION" ]]; then
        echo "$TAG release notes do not start with: # CodexMonitor $VERSION" >&2
        exit 1
    fi
else
    TARGET_SHA="$CURRENT_MAIN_SHA"
    if (( behind > 0 )); then
        echo "Local main is behind origin/main; update it before releasing" >&2
        exit 1
    fi
    if [[ -n "$LOCAL_TAG_SHA" || -n "$REMOTE_TAG_SHA" ]]; then
        echo "Tag already exists: $TAG (use --resume to continue it)" >&2
        exit 1
    fi
    if [[ -n "$LATEST_VERSION" ]] && ! semver_is_greater "$VERSION" "$LATEST_VERSION"; then
        echo "Version $VERSION must be greater than latest release $LATEST_VERSION" >&2
        exit 1
    fi
    if [[ "$(head -n 1 RELEASE_NOTES.md)" != "# CodexMonitor $VERSION" ]]; then
        echo "The first line of RELEASE_NOTES.md must be: # CodexMonitor $VERSION" >&2
        exit 1
    fi
fi

gh auth status >/dev/null
preflight_homebrew

if [[ "$SKIP_CHECKS" == false && "$RESUME" == false ]]; then
    echo "==> Running release checks"
    SDK_PATH="${SWIFT_BUILD_SDK:-$(xcrun --sdk macosx --show-sdk-path)}"
    TARGET_ARCH="$(uname -m)"
    swift build --build-system native --sdk "$SDK_PATH"
    xcrun swiftc -parse-as-library \
        -sdk "$SDK_PATH" \
        -target "$TARGET_ARCH-apple-macosx15.0" \
        -module-cache-path "$TMP_ROOT/startup-module-cache" \
        Sources/CodexMonitor/Services/ApplicationStartup.swift \
        scripts/test_application_startup.swift \
        -o "$TMP_ROOT/startup-tests"
    "$TMP_ROOT/startup-tests"
    xcrun swiftc -parse-as-library \
        -sdk "$SDK_PATH" \
        -target "$TARGET_ARCH-apple-macosx15.0" \
        -module-cache-path "$TMP_ROOT/antigravity-module-cache" \
        Sources/CodexMonitor/Models/AntigravityQuota.swift \
        Sources/CodexMonitor/Services/AccountDisplayOrder.swift \
        scripts/test_account_display_order.swift \
        -o "$TMP_ROOT/account-display-order-tests"
    "$TMP_ROOT/account-display-order-tests"
    xcrun swiftc -parse-as-library \
        -sdk "$SDK_PATH" \
        -target "$TARGET_ARCH-apple-macosx15.0" \
        -module-cache-path "$TMP_ROOT/antigravity-module-cache" \
        Sources/CodexMonitor/Models/AntigravityQuota.swift \
        Sources/CodexMonitor/Services/AntigravityQuotaStore.swift \
        scripts/test_antigravity_quota.swift \
        -o "$TMP_ROOT/antigravity-tests"
    "$TMP_ROOT/antigravity-tests"
    xcrun swiftc -parse-as-library \
        -sdk "$SDK_PATH" \
        -target "$TARGET_ARCH-apple-macosx15.0" \
        -module-cache-path "$TMP_ROOT/antigravity-module-cache" \
        Sources/CodexMonitor/Models/AntigravityQuota.swift \
        Sources/CodexMonitor/Services/AntigravityQuotaStore.swift \
        Sources/CodexMonitor/Services/AntigravityQuotaPreferences.swift \
        Sources/CodexMonitor/Services/AntigravityQuotaMonitor.swift \
        scripts/test_antigravity_monitor.swift \
        -o "$TMP_ROOT/antigravity-monitor-tests"
    "$TMP_ROOT/antigravity-monitor-tests"
    for QUOTA_TEST in menu_bar_quota antigravity_menu_bar; do
        xcrun swiftc -parse-as-library \
            -sdk "$SDK_PATH" \
            -target "$TARGET_ARCH-apple-macosx15.0" \
            -module-cache-path "$TMP_ROOT/antigravity-module-cache" \
            Sources/CodexMonitor/Models/UsageResponse.swift \
            Sources/CodexMonitor/Models/AntigravityQuota.swift \
            Sources/CodexMonitor/Services/MenuBarQuotaAppearance.swift \
            Sources/CodexMonitor/Services/MenuBarQuotaPreferences.swift \
            Sources/CodexMonitor/Services/MenuBarQuotaSnapshot.swift \
            Sources/CodexMonitor/Services/AntigravityQuotaPreferences.swift \
            Sources/CodexMonitor/Services/MenuBarQuotaSource.swift \
            Sources/CodexMonitor/Views/MenuBarQuotaRing.swift \
            "scripts/test_$QUOTA_TEST.swift" \
            -o "$TMP_ROOT/$QUOTA_TEST-tests"
        "$TMP_ROOT/$QUOTA_TEST-tests"
    done
    xcrun swiftc -parse-as-library \
        -sdk "$SDK_PATH" \
        -target "$TARGET_ARCH-apple-macosx15.0" \
        -module-cache-path "$TMP_ROOT/antigravity-module-cache" \
        Sources/CodexMonitor/Views/AccountFocusScrollView.swift \
        scripts/test_menu_bar_account_focus.swift \
        -o "$TMP_ROOT/account-focus-tests"
    "$TMP_ROOT/account-focus-tests"
    python3 scripts/test_agy_quota_bridge.py
    python3 scripts/test_antigravity_capture.py \
        "$(swift build --build-system native --sdk "$SDK_PATH" --show-bin-path)/CodexMonitor"
    xcrun swiftc -parse-as-library \
        -sdk "$SDK_PATH" \
        -target "$TARGET_ARCH-apple-macosx15.0" \
        -module-cache-path "$TMP_ROOT/plan-module-cache" \
        Sources/CodexMonitor/Models/UsageResponse.swift \
        scripts/test_plan_display_name.swift \
        -o "$TMP_ROOT/plan-tests"
    "$TMP_ROOT/plan-tests"
    xcrun swiftc -parse-as-library \
        -sdk "$SDK_PATH" \
        -target "$TARGET_ARCH-apple-macosx15.0" \
        -module-cache-path "$TMP_ROOT/version-module-cache" \
        Sources/CodexMonitor/Services/SemanticVersionComparator.swift \
        scripts/test_semantic_version_comparator.swift \
        -o "$TMP_ROOT/version-tests"
    "$TMP_ROOT/version-tests"
    xcrun swiftc -parse-as-library \
        -sdk "$SDK_PATH" \
        -target "$TARGET_ARCH-apple-macosx15.0" \
        -module-cache-path "$TMP_ROOT/policy-module-cache" \
        Sources/CodexMonitor/Services/WeeklyQuotaActivationPolicy.swift \
        scripts/test_weekly_quota_activation_policy.swift \
        -o "$TMP_ROOT/policy-tests"
    "$TMP_ROOT/policy-tests"
    xcrun swiftc -parse-as-library \
        -sdk "$SDK_PATH" \
        -target "$TARGET_ARCH-apple-macosx15.0" \
        -module-cache-path "$TMP_ROOT/relative-time-module-cache" \
        Sources/CodexMonitor/Services/RelativeResetTime.swift \
        scripts/test_relative_reset_time.swift \
        -o "$TMP_ROOT/relative-time-tests"
    "$TMP_ROOT/relative-time-tests"
    xcrun swiftc -parse-as-library \
        -sdk "$SDK_PATH" \
        -target "$TARGET_ARCH-apple-macosx15.0" \
        -module-cache-path "$TMP_ROOT/codex-auth-bundle-module-cache" \
        Sources/CodexMonitor/Services/CodexStoredAuthBundle.swift \
        scripts/test_codex_stored_auth_bundle.swift \
        -o "$TMP_ROOT/codex-auth-bundle-tests"
    "$TMP_ROOT/codex-auth-bundle-tests"
    xcrun swiftc -parse-as-library \
        -sdk "$SDK_PATH" \
        -target "$TARGET_ARCH-apple-macosx15.0" \
        -module-cache-path "$TMP_ROOT/claude-auth-module-cache" \
        Sources/CodexMonitor/Models/Account.swift \
        Sources/CodexMonitor/Services/AuthTokenIdentity.swift \
        Sources/CodexMonitor/Services/NonInteractiveKeychain.swift \
        Sources/CodexMonitor/Services/ClaudeAuthDiscoveryService.swift \
        scripts/test_claude_auth_discovery.swift \
        -o "$TMP_ROOT/claude-auth-tests"
    "$TMP_ROOT/claude-auth-tests"
    xcrun swiftc -parse-as-library \
        -sdk "$SDK_PATH" \
        -target "$TARGET_ARCH-apple-macosx15.0" \
        -module-cache-path "$TMP_ROOT/claude-usage-module-cache" \
        Sources/CodexMonitor/Models/UsageResponse.swift \
        Sources/CodexMonitor/Services/ClaudeResetCreditsDecoder.swift \
        Sources/CodexMonitor/Services/ClaudeUsageCredential.swift \
        Sources/CodexMonitor/Services/ClaudeUsageService.swift \
        scripts/test_claude_usage.swift \
        -o "$TMP_ROOT/claude-usage-tests"
    "$TMP_ROOT/claude-usage-tests"
    xcrun swiftc -parse-as-library \
        -sdk "$SDK_PATH" \
        -target "$TARGET_ARCH-apple-macosx15.0" \
        -module-cache-path "$TMP_ROOT/claude-usage-module-cache" \
        Sources/CodexMonitor/Models/UsageResponse.swift \
        Sources/CodexMonitor/Services/ClaudeResetCreditsDecoder.swift \
        Sources/CodexMonitor/Services/ClaudeUsageCredential.swift \
        Sources/CodexMonitor/Services/ClaudeUsageService.swift \
        scripts/test_claude_cookie_usage.swift \
        -o "$TMP_ROOT/claude-cookie-usage-tests"
    "$TMP_ROOT/claude-cookie-usage-tests"
    xcrun swiftc -parse-as-library \
        -sdk "$SDK_PATH" \
        -target "$TARGET_ARCH-apple-macosx15.0" \
        -module-cache-path "$TMP_ROOT/claude-account-module-cache" \
        Sources/CodexMonitor/Models/Account.swift \
        Sources/CodexMonitor/Services/AuthTokenIdentity.swift \
        Sources/CodexMonitor/Shared/CloudSyncedAccount.swift \
        Sources/CodexMonitor/Services/BackupService.swift \
        scripts/test_claude_account_persistence.swift \
        -o "$TMP_ROOT/claude-account-persistence-tests"
    "$TMP_ROOT/claude-account-persistence-tests"
    xcrun swiftc -parse-as-library \
        -sdk "$SDK_PATH" \
        -target "$TARGET_ARCH-apple-macosx15.0" \
        -module-cache-path "$TMP_ROOT/claude-reset-module-cache" \
        Sources/CodexMonitor/Models/UsageResponse.swift \
        Sources/CodexMonitor/Services/ClaudeResetCreditsDecoder.swift \
        scripts/test_claude_reset_credits.swift \
        -o "$TMP_ROOT/claude-reset-tests"
    "$TMP_ROOT/claude-reset-tests"
    xcrun swiftc -parse-as-library \
        -sdk "$SDK_PATH" \
        -target "$TARGET_ARCH-apple-macosx15.0" \
        -module-cache-path "$TMP_ROOT/grok-billing-module-cache" \
        Sources/CodexMonitor/Services/GrokBillingUsageDecoder.swift \
        scripts/test_grok_billing_usage_decoder.swift \
        -o "$TMP_ROOT/grok-billing-tests"
    "$TMP_ROOT/grok-billing-tests"
    xcrun swiftc -parse-as-library \
        -sdk "$SDK_PATH" \
        -target "$TARGET_ARCH-apple-macosx15.0" \
        -module-cache-path "$TMP_ROOT/grok-web-module-cache" \
        Sources/CodexMonitor/Services/GrokWebUsageDecoder.swift \
        scripts/test_grok_web_usage_decoder.swift \
        -o "$TMP_ROOT/grok-web-tests"
    "$TMP_ROOT/grok-web-tests"
    xcrun swiftc -parse-as-library \
        -sdk "$SDK_PATH" \
        -target "$TARGET_ARCH-apple-macosx15.0" \
        -module-cache-path "$TMP_ROOT/five-hour-control-module-cache" \
        Sources/CodexMonitor/Services/FiveHourRefreshControl.swift \
        scripts/test_five_hour_refresh_control.swift \
        -o "$TMP_ROOT/five-hour-control-tests"
    "$TMP_ROOT/five-hour-control-tests"
    xcrun swiftc -parse-as-library \
        -sdk "$SDK_PATH" \
        -target "$TARGET_ARCH-apple-macosx15.0" \
        -module-cache-path "$TMP_ROOT/quota-allowance-module-cache" \
        Sources/CodexMonitor/Models/Account.swift \
        Sources/CodexMonitor/Models/UsageResponse.swift \
        Sources/CodexMonitor/Services/AuthTokenIdentity.swift \
        Sources/CodexMonitor/Services/QuotaAllowanceSummary.swift \
        scripts/test_quota_allowance_summary.swift \
        -o "$TMP_ROOT/quota-allowance-tests"
    "$TMP_ROOT/quota-allowance-tests"
    xcrun swiftc -parse-as-library \
        -sdk "$SDK_PATH" \
        -target "$TARGET_ARCH-apple-macosx15.0" \
        -module-cache-path "$TMP_ROOT/opencode-go-module-cache" \
        Sources/CodexMonitor/Models/UsageResponse.swift \
        Sources/CodexMonitor/Services/OpenCodeGoUsageService.swift \
        scripts/test_opencode_go_usage.swift \
        -o "$TMP_ROOT/opencode-go-tests"
    "$TMP_ROOT/opencode-go-tests"
    xcrun swiftc -parse-as-library \
        -sdk "$SDK_PATH" \
        -target "$TARGET_ARCH-apple-macosx15.0" \
        -module-cache-path "$TMP_ROOT/reset-radar-module-cache" \
        Sources/CodexMonitor/Models/CodexResetModels.swift \
        scripts/test_codex_reset_decoding.swift \
        -o "$TMP_ROOT/reset-radar-tests"
    "$TMP_ROOT/reset-radar-tests"
    xcrun swiftc -parse-as-library \
        -sdk "$SDK_PATH" \
        -target "$TARGET_ARCH-apple-macosx15.0" \
        -module-cache-path "$TMP_ROOT/reset-radar-timestamp-module-cache" \
        Sources/CodexMonitor/Services/CodexResetPostTimestamp.swift \
        scripts/test_codex_reset_post_timestamp.swift \
        -o "$TMP_ROOT/reset-radar-timestamp-tests"
    "$TMP_ROOT/reset-radar-timestamp-tests"
    xcrun swiftc -parse-as-library \
        -sdk "$SDK_PATH" \
        -target "$TARGET_ARCH-apple-macosx15.0" \
        -module-cache-path "$TMP_ROOT/reset-radar-refresh-policy-module-cache" \
        Sources/CodexMonitor/Services/CodexResetRefreshPolicy.swift \
        scripts/test_codex_reset_refresh_policy.swift \
        -o "$TMP_ROOT/reset-radar-refresh-policy-tests"
    "$TMP_ROOT/reset-radar-refresh-policy-tests"
fi

if [[ "$DRY_RUN" == true ]]; then
    echo "Dry run passed for $TAG"
    if (( ahead > 0 )); then
        echo "Would push $ahead main commit(s) before tagging"
    fi
    echo "Would push $TAG, wait for $WORKFLOW_NAME, validate the official app, and sync Homebrew"
    exit 0
fi

if [[ "$RESUME" == false ]]; then
    if (( ahead > 0 )); then
        echo "==> Pushing main"
        git push origin main
    fi

    git fetch origin main
    if [[ "$(git rev-parse origin/main)" != "$TARGET_SHA" ]]; then
        echo "origin/main changed during release checks; rerun from the updated main" >&2
        exit 1
    fi

    echo "==> Creating and pushing $TAG"
    git tag -a "$TAG" -m "CodexMonitor $VERSION"
    git push origin "$TAG"
elif [[ "$TAG_NEEDS_PUSH" == true ]]; then
    echo "==> Pushing existing local tag $TAG"
    git push origin "$TAG"
fi

if gh release view "$TAG" >/dev/null 2>&1; then
    echo "==> Reusing existing GitHub Release"
else
    echo "==> Waiting for GitHub Actions run"
    RUN_ID=""
    for _ in {1..120}; do
        RUN_ID="$(find_release_run)"
        if [[ -n "$RUN_ID" ]]; then
            break
        fi
        sleep 5
    done
    if [[ -z "$RUN_ID" ]]; then
        echo "Could not find the $WORKFLOW_NAME run for $TAG and $TARGET_SHA" >&2
        echo "Resume later with: ./scripts/release.sh $VERSION --resume" >&2
        exit 1
    fi

    if [[ "$RESUME" == true ]]; then
        RUN_STATUS="$(gh run view "$RUN_ID" --json status --jq '.status')"
        RUN_CONCLUSION="$(gh run view "$RUN_ID" --json conclusion --jq '.conclusion // empty')"
        if [[ "$RUN_STATUS" == "completed" && "$RUN_CONCLUSION" != "success" ]]; then
            echo "==> Rerunning failed GitHub Actions run $RUN_ID"
            gh run rerun "$RUN_ID"
        fi
    fi
    gh run watch "$RUN_ID" --exit-status
fi

RELEASE_URL="$(gh release view "$TAG" --json url --jq '.url')"

echo "==> Downloading and validating the official DMG"
DMG_NAME="CodexMonitor-$VERSION.dmg"
DMG_PATH="$TMP_ROOT/$DMG_NAME"
gh release download "$TAG" --pattern "$DMG_NAME" --dir "$TMP_ROOT" --clobber
hdiutil verify "$DMG_PATH"
xcrun stapler validate "$DMG_PATH"
codesign --verify --verbose=2 "$DMG_PATH"
DMG_SHA="$(shasum -a 256 "$DMG_PATH" | awk '{print $1}')"

mkdir -p "$MOUNT_POINT"
hdiutil attach "$DMG_PATH" -readonly -nobrowse -mountpoint "$MOUNT_POINT" >/dev/null
MOUNTED=true
APP_PATH="$MOUNT_POINT/CodexMonitor.app"
if [[ ! -d "$APP_PATH" ]]; then
    echo "CodexMonitor.app is missing from the official DMG" >&2
    exit 1
fi
codesign --verify --deep --strict --verbose=2 "$APP_PATH"
python3 - "$APP_PATH" <<'PY'
import pathlib, plistlib, subprocess, sys
app = pathlib.Path(sys.argv[1])
info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
result = subprocess.run(["codesign", "-d", "--entitlements", ":-", str(app)],
                        check=True, capture_output=True)
entitlements = plistlib.loads(result.stdout)
kvs = entitlements.get("com.apple.developer.ubiquity-kvstore-identifier", "")
if not kvs.endswith("." + info["CFBundleIdentifier"]) or not (app / "Contents/embedded.provisionprofile").is_file():
    raise SystemExit("Release app is missing its iCloud account-sync signing capability")
print("iCloud account-sync signing capability verified")
PY
spctl -a -vv -t exec "$APP_PATH"
/usr/bin/lipo "$APP_PATH/Contents/MacOS/CodexMonitor" -verify_arch arm64
/usr/bin/lipo "$APP_PATH/Contents/MacOS/CodexMonitor" -verify_arch x86_64
BUNDLE_VERSION="$(plutil -extract CFBundleShortVersionString raw "$APP_PATH/Contents/Info.plist")"
if [[ "$BUNDLE_VERSION" != "$VERSION" ]]; then
    echo "Official app version mismatch: expected $VERSION, got $BUNDLE_VERSION" >&2
    exit 1
fi
hdiutil detach "$MOUNT_POINT" >/dev/null
MOUNTED=false

mkdir -p "$DOWNLOADS_DIR"
cp "$DMG_PATH" "$DOWNLOADS_DIR/$DMG_NAME"

if [[ "$SKIP_HOMEBREW" == false ]]; then
    echo "==> Updating Homebrew casks"
    for cask_file in "${CASK_FILES[@]}"; do
        ruby -pi -e "gsub(/^  version \"[^\"]+\"$/, '  version \"$VERSION\"'); gsub(/^  sha256 \"[^\"]+\"$/, '  sha256 \"$DMG_SHA\"')" "$cask_file"
        grep -Fqx "  version \"$VERSION\"" "$cask_file"
        grep -Fqx "  sha256 \"$DMG_SHA\"" "$cask_file"
    done

    (
        cd "$TAP_WORK_REPO"
        git diff --check
        ruby -c Casks/codex-multi-monitor.rb
        ruby -c Casks/codexmonitor.rb
        brew style Casks/codex-multi-monitor.rb Casks/codexmonitor.rb
        if ! git diff --quiet || ! git diff --cached --quiet; then
            git add Casks/codex-multi-monitor.rb Casks/codexmonitor.rb
            git commit -m "chore: update CodexMonitor to $VERSION"
        fi
        git push origin HEAD:main
        LOCAL_TAP_SHA="$(git rev-parse HEAD)"
        REMOTE_TAP_SHA="$(git ls-remote origin refs/heads/main | awk '{print $1}')"
        if [[ "$LOCAL_TAP_SHA" != "$REMOTE_TAP_SHA" ]]; then
            echo "Homebrew tap push verification failed" >&2
            exit 1
        fi
    )
fi

echo
echo "Released $TAG"
echo "Release: $RELEASE_URL"
echo "DMG: $DOWNLOADS_DIR/$DMG_NAME"
echo "SHA-256: $DMG_SHA"
