#!/bin/zsh
# Builds Soundiver. Needs Xcode and XcodeGen (brew install xcodegen).
#
#   Tools/build.sh                   the app, in build/Build/Products/Release
#   Tools/build.sh install           the same, put in /Applications
#   Tools/build.sh debug             a debug build
#   Tools/build.sh test              the tests
#   Tools/build.sh plugins           the Sampler and Host plug-ins, in build/Build/Products/Release
#   Tools/build.sh install-plugins   the same, the Audio Units and the VST3 put in ~/Library/Audio/Plug-Ins
#   Tools/build.sh install-aax       the same with the AAX, which only Pro Tools Developer opens (they aren't signed by PACE)
#   Tools/build.sh package           the installer, build/Soundiver-<version>-macOS.pkg: the app, the VST3 and the Audio Units
set -e
cd "${0:h}/.."
products=build/Build/Products/Release

build() {
    local flags=()
    # What others will open doesn't say in which folder it was built: the C code of the packages would write it there.
    [[ $* == *Release* ]] && flags=("OTHER_CFLAGS=\$(inherited) \"-fmacro-prefix-map=$PWD=.\"")
    xcodebuild -project Soundiver.xcodeproj -scheme $scheme -derivedDataPath build "$@" $flags 2>&1 \
        | grep -E "error:|warning:|✘|✔|Test run|BUILD|TEST" | grep -v "^ \|/strip: warning" | sort -u
    return ${pipestatus[1]}
}

# Puts a bundle in a folder, in place of the one that is there: only once the new one is complete, and never another build of
# Soundiver (one with another bundle identifier), which has to be taken out by hand.
install_bundle() {
    local target="$2/${1:t}" new="$2/.new-${1:t}"
    if [[ -e $target && $(bundle_id $1) != $(bundle_id $target) ]]; then
        echo "$target is another build of Soundiver ($(bundle_id $target)): not replaced." >&2
        return 1
    fi
    mkdir -p "$2"
    rm -rf "$new"
    ditto "$1" "$new"
    rm -rf "$target"
    mv "$new" "$target"
}
bundle_id() { /usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "$1/Contents/Info.plist"; }

# One part of the installer: its name, the folder where it goes, then its bundles. What pkgbuild is given after "--" goes to it.
package_part() {
    local name=$1 folder=$2; shift 2
    local root=$work/$name plist=$work/$name.plist extra=() i=0
    mkdir -p $root
    while (( $# )) && [[ $1 != -- ]]; do ditto --norsrc --noextattr --noacl "$products/$1" "$root/$1"; shift; done
    extra=("${@:2}")
    # Always in that folder, even when a copy of it is elsewhere on the Mac, and always replaced, even by an older version.
    pkgbuild --quiet --analyze --root $root $plist
    while /usr/libexec/PlistBuddy -c "Print :$i" $plist &>/dev/null; do
        for key in BundleIsRelocatable BundleIsVersionChecked; do
            /usr/libexec/PlistBuddy -c "Delete :$i:$key" $plist &>/dev/null || true
            /usr/libexec/PlistBuddy -c "Add :$i:$key bool false" $plist
        done
        i=$((i + 1))
    done
    (( i )) || { echo "No bundle in $name." >&2; return 1 }
    pkgbuild --quiet --root $root --component-plist $plist --install-location "$folder" \
        --identifier $id.pkg.$name --version $version $extra $work/parts/$name.pkg 2>&1 \
        | { grep -v "^write: Permission denied$" || true }  # macOS 27's pkgbuild says it of every bundle: nothing is missing.
    return ${pipestatus[1]}
}

case "$1" in
    ""|install|debug|test|plugins|install-plugins|install-aax|package) ;;
    *) echo "Unknown: $1. See the top of Tools/build.sh." >&2; exit 2 ;;
esac

Tools/fetch-speech.sh
xcodegen generate --quiet
scheme=Soundiver
case "$1" in
    test) build -configuration Debug test ;;
    debug) build -configuration Debug build ;;
    plugins|install-plugins|install-aax)
        scheme=Plugins
        build -configuration Release -destination "generic/platform=macOS" build
        echo "Built in $products"
        [[ $1 == plugins ]] && exit
        # A DAW that is open keeps the old ones until it's opened again.
        for name in Sampler Host; do
            install_bundle "$products/Soundiver $name.component" ~/Library/Audio/Plug-Ins/Components
            install_bundle "$products/Soundiver $name.vst3" ~/Library/Audio/Plug-Ins/VST3
            if [[ $1 == install-aax ]]; then install_bundle "$products/Soundiver $name.aaxplugin" "/Library/Application Support/Avid/Audio/Plug-Ins"; fi
        done
        # macOS lists the Audio Units again.
        killall -q AudioComponentRegistrar || true
        echo "Installed in ~/Library/Audio/Plug-Ins" ;;
    package)
        # For both processors, whatever this Mac's is. Without the debug symbols, which name the folder of each source file; the functions keep their names, for the crash reports.
        for scheme in Soundiver Plugins; do
            build -configuration Release -destination "generic/platform=macOS" DEPLOYMENT_POSTPROCESSING=YES STRIP_INSTALLED_PRODUCT=YES STRIP_STYLE=debugging build
        done
        id=$(bundle_id $products/Soundiver.app)
        version=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" $products/Soundiver.app/Contents/Info.plist)
        work=build/package
        rm -rf $work
        mkdir -p $work/parts $work/resources
        package_part app /Applications Soundiver.app
        package_part vst3 /Library/Audio/Plug-Ins/VST3 "Soundiver Sampler.vst3" "Soundiver Host.vst3"
        package_part au /Library/Audio/Plug-Ins/Components "Soundiver Sampler.component" "Soundiver Host.component" -- --scripts Installer/Scripts
        for bundle in $work/(app|vst3|au)/*; do
            codesign --verify --deep --strict "$bundle"
            for binary in "$bundle"/Contents/MacOS/*; do
                [[ " $(lipo -archs "$binary") " == *" arm64 "* && " $(lipo -archs "$binary") " == *" x86_64 "* ]] || { echo "$binary isn't for both processors." >&2; exit 1 }
            done
        done
        if grep -rlF "$HOME/" $work/(app|vst3|au); then echo "These say in which folder they were built." >&2; exit 1; fi
        cp ../LICENSE $work/resources/LICENSE.txt
        sed -e "s/@ID@/$id/g" -e "s/@VERSION@/$version/g" Installer/Distribution.xml > $work/Distribution.xml
        productbuild --quiet --distribution $work/Distribution.xml --package-path $work/parts --resources $work/resources build/Soundiver-$version-macOS.pkg
        rm -rf $work
        echo "Built: build/Soundiver-$version-macOS.pkg" ;;
    *)
        build -configuration Release build
        echo "Built: $products/Soundiver.app"
        [[ $1 == install ]] || exit 0
        install_bundle $products/Soundiver.app /Applications
        # With the date of the build folder's app, macOS can go back to an old icon it has in its cache.
        touch /Applications/Soundiver.app
        /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/Soundiver.app
        echo "Installed in /Applications"
        if pgrep -qf "^/Applications/Soundiver.app/Contents/MacOS/Soundiver"; then echo "Soundiver is open: quit it and open it again to get this version"; fi ;;
esac
