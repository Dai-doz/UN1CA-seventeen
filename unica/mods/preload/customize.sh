# KernelSU Next
# Install the official KernelSU-Next manager release that matches the
# KernelSU-Next revision pinned in this target's kernel tree, e.g.
# v3.4.0-legacy-12-g8869bd76 -> release v3.4.0. The kernels are built with the
# default (official) manager signature, so the release APK is recognised.
APK_PATH="system/preload/KernelSU-Next/com.rifsxd.ksunext-mesa==/base.apk"
KERNELSU_DIR="$OUT_DIR/kernel_tmp-$TARGET_PLATFORM/KernelSU-Next"

if [ -d "$KERNELSU_DIR" ]; then
    KERNELSU_TAG="$(git -C "$KERNELSU_DIR" describe --tags --abbrev=0 2> /dev/null)"
    # Release tags are vX.Y.Z; the legacy kernel branch tags vX.Y.Z-legacy.
    KERNELSU_RELEASE="$(grep -oE "^v[0-9]+\.[0-9]+\.[0-9]+" <<< "$KERNELSU_TAG")"
    if [ ! "$KERNELSU_RELEASE" ]; then
        ABORT "Cannot derive a KernelSU-Next release from the kernel tag \"$KERNELSU_TAG\""
    fi

    KERNELSU_ASSETS_URL="$(printf "https://%s/%s/%s/releases/expanded_assets/%s" "github.com" "KernelSU-Next" "KernelSU-Next" "$KERNELSU_RELEASE")"
    KERNELSU_REL_PATH="$(curl -fsSL "$KERNELSU_ASSETS_URL" | \
        grep -oE "/KernelSU-Next/KernelSU-Next/releases/download/${KERNELSU_RELEASE}/KernelSU_Next_v[0-9.]+_[0-9]+-release\.apk" | head -n 1)"
    if [ ! "$KERNELSU_REL_PATH" ]; then
        ABORT "No KernelSU-Next $KERNELSU_RELEASE release APK was found"
    fi
    KERNELSU_URL="https://github.com${KERNELSU_REL_PATH}"

    LOG "- Downloading KernelSU-Next $KERNELSU_RELEASE manager (kernel: $KERNELSU_TAG)"
    DOWNLOAD_FILE "$KERNELSU_URL" "$WORK_DIR/system/$APK_PATH" || \
        ABORT "Failed to download $KERNELSU_URL"
else
    LOG "- No KernelSU-Next kernel tree for $TARGET_PLATFORM; skipping the manager app"
    rm -rf "$WORK_DIR/system/system/preload/KernelSU-Next"
fi
unset KERNELSU_DIR KERNELSU_TAG KERNELSU_RELEASE KERNELSU_ASSETS_URL KERNELSU_REL_PATH KERNELSU_URL

while IFS= read -r i; do
    i="${i//$WORK_DIR\/system\//}"

    if [ -d "$WORK_DIR/system/$i" ]; then
        SET_METADATA "system" "$i" 0 0 755 "u:object_r:system_file:s0"
    else
        SET_METADATA "system" "$i" 0 0 644 "u:object_r:system_file:s0"
    fi

    if [[ "$i" == *".apk" ]] && \
            ! grep -q "$i" "$WORK_DIR/system/system/etc/vpl_apks_count_list.txt"; then
        LOG "- Adding \"$i\" to /system/system/etc/vpl_apks_count_list.txt"
        EVAL "echo \"$i\" >> \"$WORK_DIR/system/system/etc/vpl_apks_count_list.txt\""
    fi
done <<< "$(find "$WORK_DIR/system/system/preload")"

# Samsung Internet Browser
# https://play.google.com/store/apps/details?id=com.sec.android.app.sbrowser
LOG "- Downloading Samsung Internet app"
DOWNLOAD_FILE "$(GET_GALAXY_STORE_DOWNLOAD_URL "com.sec.android.app.sbrowser")" \
    "$WORK_DIR/system/system/preload/SBrowser/SBrowser.apk"

while IFS= read -r i; do
    i="${i//$WORK_DIR\/system\//}"

    if [ -d "$WORK_DIR/system/$i" ]; then
        SET_METADATA "system" "$i" 0 0 755 "u:object_r:system_file:s0"
    else
        SET_METADATA "system" "$i" 0 0 644 "u:object_r:system_file:s0"
    fi

    if [[ "$i" == *".apk" ]] && \
            ! grep -q "$i" "$WORK_DIR/system/system/etc/vpl_apks_count_list.txt"; then
        LOG "- Adding \"$i\" to /system/system/etc/vpl_apks_count_list.txt"
        EVAL "echo \"$i\" >> \"$WORK_DIR/system/system/etc/vpl_apks_count_list.txt\""
    fi
done <<< "$(find "$WORK_DIR/system/system/preload")"
