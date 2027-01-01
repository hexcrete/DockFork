#!/bin/bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
output="$root/fork/dist"
version=""
prepare_only=false
include_working_tree=false
development=false
optimized=false
clean_old_builds=false
signing_identity="-"
configuration=Release

usage() {
    cat <<'EOF'
Usage: ./fork/package.sh [--output DIRECTORY] [--version X.Y.Z] [--prepare-only] [--include-working-tree] [--clean-old-builds]
       ./fork/package.sh --dev [--optimized] [--signing-identity CERTIFICATE_SHA1] [--clean-old-builds]

Build committed HEAD as an Apple Silicon, ad-hoc-signed DockFork release.
Release mode performs no account, provisioning, installation, launch or publication operations.
--prepare-only creates the patched source snapshot without building it.
--include-working-tree includes tracked app/source changes for local testing only.
--dev builds Debug with tracked source changes, certificate-signs, replaces and
      launches the fixed local app at fork/dist/dev/DockFork.app. No release ZIP.
--optimized requires --dev; enables Swift -O and disables code coverage for local
      comparison. Keeps Debug-specific code and development identity/signing.
--signing-identity selects a local Apple Development certificate for --dev.
--clean-old-builds removes older recognized local-test/development build folders
      from the output directory after success. Keeps the current build, installed
      development app, Release packages, unrelated folders and symlinks.
Version and upstream ancestry are recorded in fork/version.json; --version overrides
only the DockFork version for this build.
EOF
}

prune_old_builds() {
    /usr/bin/ruby - "$output" "$destination" <<'RUBY'
require 'fileutils'
require 'json'
output, current = ARGV.map { |path| File.realpath(path) }
abort 'Current build must be inside the output directory.' unless File.dirname(current) == output
Dir.children(output).sort.each do |name|
    match = /\ADockFork-([0-9a-f]{7})-working-[A-Za-z0-9]{6}\z/.match(name)
    next unless match
    path = File.join(output, name)
    next if path == current || File.symlink?(path) || !File.directory?(path)
    next if File.exist?(File.join(path, 'SHA256SUMS.txt')) || File.symlink?(File.join(path, 'SHA256SUMS.txt')) || !Dir.glob(File.join(path, '*.zip')).empty?
    pid_file = File.join(path, '.build-pid')
    if File.exist?(pid_file) || File.symlink?(pid_file)
        next if File.symlink?(pid_file) || !File.file?(pid_file)
        begin
            pid = File.read(pid_file).strip
            next unless /\A[1-9][0-9]*\z/.match?(pid)
            Process.kill(0, Integer(pid))
            next
        rescue Errno::ESRCH
            # A stopped build can be pruned; live or inaccessible processes cannot.
        rescue Errno::EPERM, Errno::ENOENT, RangeError
            next
        end
    end
    record = File.join(path, 'SOURCE-COMMIT.txt')
    metadata = File.join(path, 'BUILD-METADATA.json')
    next unless [record, metadata].all? { |file| File.file?(file) && !File.symlink?(file) }
    begin
        commit = File.read(record).strip
        info = JSON.parse(File.read(metadata))
    rescue JSON::ParserError, Errno::ENOENT
        next
    end
    next unless /\A[0-9a-f]{40}\z/.match?(commit) && commit.start_with?(match[1]) && info.is_a?(Hash) && info['sourceCommit'] == commit
    begin
        FileUtils.remove_entry_secure(path)
    rescue Errno::ENOENT
        next
    end
    puts "Removed old local build: #{path}"
end
RUBY
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --output|--version|--signing-identity)
            [[ $# -ge 2 && -n "$2" ]] || { usage >&2; exit 2; }
            case "$1" in
                --output) output="$2" ;;
                --version) version="$2" ;;
                --signing-identity) signing_identity="$2" ;;
            esac
            shift 2
            ;;
        --prepare-only) prepare_only=true; shift ;;
        --include-working-tree) include_working_tree=true; shift ;;
        --dev) development=true; shift ;;
        --optimized) optimized=true; shift ;;
        --clean-old-builds) clean_old_builds=true; shift ;;
        --help|-h) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
done

if $optimized && ! $development; then
    echo '--optimized requires --dev; release packaging is unchanged.' >&2
    exit 2
fi

[[ $(uname -s) == Darwin ]] || { echo 'macOS is required.' >&2; exit 1; }
if [[ -n "$version" && ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo 'Version must be X.Y.Z.' >&2
    exit 2
fi
if $development; then
    configuration=Debug
    include_working_tree=true
    identities=$(security find-identity -v -p codesigning | awk '/"Apple Development:/ {print $2}')
    if [[ "$signing_identity" == - ]]; then
        count=$(printf '%s\n' "$identities" | awk 'NF {count++} END {print count+0}')
        [[ "$count" == 1 ]] || {
            echo 'Choose one valid Apple Development certificate with --signing-identity SHA1.' >&2
            exit 1
        }
        signing_identity="$identities"
    fi
    if [[ ! "$signing_identity" =~ ^[A-Fa-f0-9]{40}$ ]] || \
        ! printf '%s\n' "$identities" | grep -Fxiq "$signing_identity"; then
        echo 'The selected Apple Development signing identity is not available.' >&2
        exit 1
    fi
elif [[ "$signing_identity" != - ]]; then
    echo '--signing-identity is only supported with --dev; release signing remains ad-hoc.' >&2
    exit 2
fi

commit=$(git -C "$root" rev-parse HEAD)
short_commit=${commit:0:7}
label="$short_commit"
if $include_working_tree; then label="${short_commit}-working"; fi
mkdir -p "$output"
output=$(cd "$output" && pwd)
destination=$(mktemp -d "$output/DockFork-${label}-XXXXXX")
work=$(mktemp -d "${TMPDIR:-/tmp}/DockFork-package-XXXXXX")
cleanup() {
    if [[ -n "${installation:-}" ]]; then
        if [[ -d "$installation/previous.app" && ! -e "$dev_app" ]]; then
            mv "$installation/previous.app" "$dev_app"
        fi
        rm -rf "$installation"
    fi
    rm -rf "$work"
    rm -f "$destination/.build-pid"
}
trap cleanup EXIT
printf '%s\n' "$$" > "$destination/.build-pid"
source_dir="$work/source"
mkdir -p "$source_dir"

version_record="$work/version.json"
if $include_working_tree; then
    cp "$root/fork/version.json" "$version_record"
else
    if ! git -C "$root" show "$commit:fork/version.json" > "$version_record"; then
        echo 'Release builds require a committed fork/version.json.' >&2
        exit 1
    fi
fi
/usr/bin/ruby "$root/fork/packaging/version_metadata.rb" "$root" "$commit" "$version" \
    "$version_record" "$destination/BUILD-METADATA.json"
read -r version upstream_release upstream_commit upstream_release_commit upstream_changes < <(
    /usr/bin/ruby -rjson -e 'metadata = JSON.parse(File.read(ARGV[0])); puts %w[forkVersion upstreamRelease upstreamCommit upstreamReleaseCommit upstreamIncludesChanges].map { |key| metadata.fetch(key) }.join(" ")' "$destination/BUILD-METADATA.json"
)

# Archive committed sources, never the local Dev project identity or preferences.
git -C "$root" archive "$commit" | tar -xf - -C "$source_dir"
git -C "$root" archive --format=tar.gz --prefix=DockDoor-source/ "$commit" > "$destination/DockFork-${short_commit}-source.tar.gz"
if $include_working_tree; then
    git -C "$root" diff --binary "$commit" -- DockDoor Assets BuildTools DockDoorTests > "$destination/WORKING-TREE.patch"
    if [[ -s "$destination/WORKING-TREE.patch" ]]; then
        git -C "$source_dir" apply --check "$destination/WORKING-TREE.patch"
        git -C "$source_dir" apply "$destination/WORKING-TREE.patch"
    fi
    echo 'Local test build: includes tracked source changes, excludes local project identity and untracked files.'
fi
git -C "$source_dir" apply --check "$root/fork/packaging/DockFork.patch"
git -C "$source_dir" apply "$root/fork/packaging/DockFork.patch"

# Scope identity changes to the app target, not its Swift package dependencies.
/usr/bin/ruby - "$source_dir/DockDoor.xcodeproj/project.pbxproj" "$version" <<'RUBY'
path, version = ARGV
project = File.read(path)
count = 0
project.gsub!(/\t\t[0-9A-F]+ \/\* (?:Debug|Release) \*\/ = \{\n.*?\n\t\t\};/m) do |block|
    next block unless block.include?('INFOPLIST_FILE = DockDoor/Info.plist;')
    count += 1
    replacements = {
        'PRODUCT_NAME' => 'DockFork',
        'PRODUCT_BUNDLE_IDENTIFIER' => 'io.github.hexcrete.DockFork',
        'INFOPLIST_KEY_CFBundleDisplayName' => 'DockFork',
        'INFOPLIST_KEY_NSAppleEventsUsageDescription' => '"DockFork uses AppleEvents to fetch music info from Music and Spotify."',
        'INFOPLIST_KEY_NSCalendarsUsageDescription' => '"DockFork uses EventKit to fetch task info from Calendar."'
    }
    unless version.empty?
        replacements['MARKETING_VERSION'] = version
        replacements['CURRENT_PROJECT_VERSION'] = version
    end
    replacements.each do |key, value|
        pattern = /^(\s*#{Regexp.escape(key)} = )[^\n]+;/
        abort "Unexpected app setting: #{key}" unless block.scan(pattern).size == 1
        block.sub!(pattern) { "#{$1}#{value};" }
    end
    block.sub!("\t\t\t\tPRODUCT_NAME = DockFork;", "\t\t\t\tPRODUCT_NAME = DockFork;\n\t\t\t\tPRODUCT_MODULE_NAME = DockDoor;\n\t\t\t\tEXECUTABLE_NAME = DockFork;\n\t\t\t\tINFOPLIST_KEY_CFBundleName = DockFork;")
    block
end
abort 'Expected exactly two DockDoor app configurations' unless count == 2
File.write(path, project)
RUBY

plist="$source_dir/DockDoor/Info.plist"
for key in SUFeedURL SUPublicEDKey SUEnableDownloaderService SUEnableInstallerLauncherService; do
    /usr/libexec/PlistBuddy -c "Delete :$key" "$plist"
done
/usr/libexec/PlistBuddy -c 'Add :SUEnableAutomaticChecks bool false' "$plist"
/usr/libexec/PlistBuddy -c 'Add :SUAllowsAutomaticUpdates bool false' "$plist"
/usr/libexec/PlistBuddy -c 'Add :SUSendProfileInfo bool false' "$plist"
/usr/libexec/PlistBuddy -c 'Add :DockForkDistribution bool true' "$plist"
/usr/libexec/PlistBuddy -c "Add :DockForkUpstreamRelease string $upstream_release" "$plist"
/usr/libexec/PlistBuddy -c "Add :DockForkUpstreamCommit string $upstream_commit" "$plist"
/usr/libexec/PlistBuddy -c "Add :DockForkUpstreamReleaseCommit string $upstream_release_commit" "$plist"
/usr/libexec/PlistBuddy -c "Add :DockForkUpstreamIncludesChanges bool $upstream_changes" "$plist"
/usr/libexec/PlistBuddy -c "Add :DockForkSourceCommit string $commit" "$plist"
if $development; then
    /usr/libexec/PlistBuddy -c "Add :DockForkOptimizedDevelopment bool $optimized" "$plist"
fi

cp "$root/fork/packaging/DockFork.patch" "$destination/DockFork.patch"
printf '%s\n' "$commit" > "$destination/SOURCE-COMMIT.txt"
shasum -a 256 "$root/fork/packaging/DockFork.patch" | awk '{print $1}' > "$destination/PACKAGING-PATCH-SHA256.txt"

if $prepare_only; then
    mv "$source_dir" "$destination/source"
    if $clean_old_builds; then prune_old_builds; fi
    printf 'Prepared source only: %s\n' "$destination/source"
    exit 0
fi

os_major=$(sw_vers -productVersion | cut -d. -f1)
xcode_major=$(xcodebuild -version | awk '/^Xcode / {split($2, v, "."); print v[1]}')
[[ "$os_major" -ge 27 && "$xcode_major" -ge 27 ]] || {
    echo 'Building requires macOS 27 and Xcode 27 or later.' >&2
    exit 1
}

build_args=(
    -project "$source_dir/DockDoor.xcodeproj" -scheme DockDoor
    -configuration "$configuration" -derivedDataPath "$work/DerivedData"
    -destination 'generic/platform=macOS' ARCHS=arm64 ONLY_ACTIVE_ARCH=NO
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM=
    ENABLE_HARDENED_RUNTIME=NO
)
if ! $development; then
    build_args+=(ENABLE_CODE_COVERAGE=NO)
fi
if $optimized; then
    build_args+=(SWIFT_OPTIMIZATION_LEVEL=-O ENABLE_CODE_COVERAGE=NO)
fi
printf 'Building DockFork %s (%s, optimized development: %s), upstream %s at %s; log: %s\n' "$version" "$configuration" "$optimized" "$upstream_release" "$upstream_commit" "$destination/build.log"
if ! xcodebuild "${build_args[@]}" build > "$destination/build.log" 2>&1; then
    tail -n 50 "$destination/build.log" >&2
    exit 1
fi

app="$destination/DockFork.app"
ditto "$work/DerivedData/Build/Products/$configuration/DockFork.app" "$app"
app_plist="$app/Contents/Info.plist"
[[ $(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app_plist") == io.github.hexcrete.DockFork ]]
[[ $(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$app_plist") == DockFork ]]
[[ $(/usr/libexec/PlistBuddy -c 'Print :DockForkDistribution' "$app_plist") == true ]]
[[ $(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app_plist") == "$version" ]]
[[ $(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app_plist") == "$version" ]]
[[ $(/usr/libexec/PlistBuddy -c 'Print :DockForkUpstreamRelease' "$app_plist") == "$upstream_release" ]]
[[ $(/usr/libexec/PlistBuddy -c 'Print :DockForkUpstreamCommit' "$app_plist") == "$upstream_commit" ]]
[[ $(/usr/libexec/PlistBuddy -c 'Print :DockForkUpstreamReleaseCommit' "$app_plist") == "$upstream_release_commit" ]]
[[ $(/usr/libexec/PlistBuddy -c 'Print :DockForkUpstreamIncludesChanges' "$app_plist") == "$upstream_changes" ]]
[[ $(/usr/libexec/PlistBuddy -c 'Print :DockForkSourceCommit' "$app_plist") == "$commit" ]]
if /usr/libexec/PlistBuddy -c 'Print :SUFeedURL' "$app_plist" >/dev/null 2>&1; then
    echo 'Unsafe package: upstream update feed remains.' >&2
    exit 1
fi
[[ $(lipo -archs "$app/Contents/MacOS/DockFork") == arm64 ]]

# Sign nested code inside-out, including Sparkle's bundled helpers.
while IFS= read -r -d '' file; do
    if /usr/bin/file -b "$file" | grep -q 'Mach-O'; then
        if ! $development; then /usr/bin/strip -S "$file"; fi
        codesign --force --sign "$signing_identity" --timestamp=none --options 0 "$file"
    fi
done < <(find "$app/Contents" -type f -print0)
while IFS= read -r -d '' bundle; do
    codesign --force --sign "$signing_identity" --timestamp=none --options 0 "$bundle"
done < <(find "$app/Contents" -depth -type d \( -name '*.app' -o -name '*.xpc' -o -name '*.framework' \) -print0)
codesign --force --sign "$signing_identity" --timestamp=none --options 0 \
    --entitlements "$root/fork/packaging/DockFork.entitlements" "$app"
codesign --verify --deep --strict --verbose=2 "$app"

if $development; then
    dev_directory="$output/dev"
    dev_app="$dev_directory/DockFork.app"
    mkdir -p "$dev_directory"
    [[ ! -L "$dev_app" ]] || { echo 'Refusing to replace a symlinked development app.' >&2; exit 1; }
    if [[ -e "$dev_app" ]]; then
        [[ $(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$dev_app/Contents/Info.plist") == io.github.hexcrete.DockFork ]] || {
            echo 'Refusing to replace a different application at the development path.' >&2
            exit 1
        }
    fi
    installation=$(mktemp -d "$dev_directory/.DockFork-install-XXXXXX")
    ditto "$app" "$installation/DockFork.app"
    codesign --verify --deep --strict "$installation/DockFork.app"
    # Replace only after a successful build and signature verification.
    osascript -l JavaScript <<'JXA'
ObjC.import('AppKit');
var apps = $.NSWorkspace.sharedWorkspace.runningApplications;
for (var i = 0; i < apps.count; i++) {
    var app = apps.objectAtIndex(i);
    if (ObjC.unwrap(app.bundleIdentifier) === 'io.github.hexcrete.DockFork') {
        if (!app.terminate) throw new Error('DockFork refused termination');
    }
}
JXA
    still_running=true
    for ((attempt=0; attempt<5; attempt++)); do
        if pgrep -f '/Contents/MacOS/DockFork( |$)' >/dev/null; then
            sleep 1
            continue
        else
            status=$?
            [[ "$status" == 1 ]] || {
                echo 'Cannot verify that DockFork has exited; leaving the installed app unchanged.' >&2
                exit 1
            }
            still_running=false
            break
        fi
    done
    if $still_running; then
        echo 'DockFork is still running; quit it before replacing the development app.' >&2
        exit 1
    fi
    if [[ -e "$dev_app" ]]; then mv "$dev_app" "$installation/previous.app"; fi
    mv "$installation/DockFork.app" "$dev_app"
    # Launch Services may still route an ordinary open to the process that just exited (-600).
    open -n "$dev_app"
    expected_executable="$(cd "$dev_app/Contents/MacOS" && pwd -P)/DockFork"
    for ((attempt=0; attempt<50; attempt++)); do
        if pid=$(pgrep -x DockFork) && [[ "$pid" =~ ^[0-9]+$ ]] &&
            [[ "$(ps -ww -p "$pid" -o comm=)" == "$expected_executable" ]]; then
            break
        fi
        sleep 0.1
    done
    if (( attempt == 50 )); then
        echo "Cannot confirm a single DockFork process at $expected_executable." >&2
        exit 1
    fi
    if $clean_old_builds; then prune_old_builds; fi
    printf 'Local certificate-signed development app launched: %s\n' "$dev_app"
    exit 0
fi

app_version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app_plist")
archive="DockFork-${app_version}-${label}-arm64.zip"
ditto -c -k --sequesterRsrc --keepParent "$app" "$destination/$archive"
cp "$root/fork/presets/DockFork-Showcase.json" "$destination/DockFork-Showcase.json"
cp "$root/LICENSE" "$destination/LICENSE"
cp "$root/fork/packaging/INSTALL.md" "$destination/INSTALL.md"
(
    cd "$destination"
    shasum -a 256 "$archive" "DockFork-${short_commit}-source.tar.gz" \
        DockFork-Showcase.json DockFork.patch INSTALL.md LICENSE SOURCE-COMMIT.txt \
        PACKAGING-PATCH-SHA256.txt BUILD-METADATA.json > SHA256SUMS.txt
    if $include_working_tree; then shasum -a 256 WORKING-TREE.patch >> SHA256SUMS.txt; fi
)
if $clean_old_builds; then prune_old_builds; fi
printf 'Package ready (ad-hoc signed, not notarized): %s\n' "$destination"
