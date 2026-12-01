# [
EXTREMEKRNL_REPO="https://github.com/Android-Artisan/android_kernel_samsung_exynos990"
EXTREMEKRNL_BRANCH="bpf111"

KERNEL_MODEL="$TARGET_CODENAME"
KERNEL_CACHE_VERSION="2"
KERNEL_PATCH_DIR="$MODPATH/patches"

GET_FILE_SHA256()
{
    sha256sum "$1" | cut -d " " -f 1
}

GET_KERNEL_PATCHSET_DIGEST()
{
    local PATCH
    local PATCHES=("$KERNEL_PATCH_DIR"/*.patch)

    for PATCH in "${PATCHES[@]}"; do
        [ -e "$PATCH" ] || continue
        printf '%s  %s/%s\n' "$(GET_FILE_SHA256 "$PATCH")" \
            "$(basename "$(dirname "$PATCH")")" "$(basename "$PATCH")"
    done | sha256sum | cut -d " " -f 1
}

GET_KERNEL_CACHE_KEY()
{
    {
        printf 'cache-version=%s\n' "$KERNEL_CACHE_VERSION"
        git -C "$KERNEL_TMP_DIR" rev-parse HEAD
        git -C "$KERNEL_TMP_DIR" diff --no-ext-diff --binary
        git -C "$KERNEL_TMP_DIR" diff --cached --no-ext-diff --binary
        git -C "$KERNEL_TMP_DIR" submodule status --recursive
        printf 'patchset=%s\n' "$(GET_KERNEL_PATCHSET_DIGEST)"
        printf 'integration=%s\n' "$(GET_FILE_SHA256 "$MODPATH/customize.sh")"
        printf 'main: model=%s ksu=y recovery=n\n' "$KERNEL_MODEL"
        if [[ "$TARGET_CODENAME" != "r8s" ]] && [[ "$TARGET_CODENAME" != "z3s" ]]; then
            printf 'main: model=%s ksu=n recovery=n dt_overlay=y\n' "${TARGET_CODENAME}lte"
        fi
    } | sha256sum | cut -d " " -f 1
}

GET_CACHE_VALUE()
{
    local CACHE_FILE="$1"
    local KEY="$2"

    sed -n "s/^${KEY}=//p" "$CACHE_FILE" | head -n 1
}

GET_BOOT_KERNEL_SHA256()
{
    local BOOT_IMAGE="$1"
    local KERNEL_SIZE
    local MAGIC
    local PAGE_SIZE

    MAGIC="$(dd if="$BOOT_IMAGE" bs=8 count=1 status=none 2>/dev/null)"
    [ "$MAGIC" = "ANDROID!" ] || return 1

    KERNEL_SIZE="$(od -An -tu4 -j8 -N4 "$BOOT_IMAGE" | tr -d ' ')"
    PAGE_SIZE="$(od -An -tu4 -j36 -N4 "$BOOT_IMAGE" | tr -d ' ')"
    [[ "$KERNEL_SIZE" =~ ^[0-9]+$ ]] || return 1
    [[ "$PAGE_SIZE" =~ ^[0-9]+$ ]] || return 1
    [ "$KERNEL_SIZE" -gt 0 ] || return 1
    [ "$PAGE_SIZE" -gt 0 ] || return 1

    dd if="$BOOT_IMAGE" bs=1M iflag=skip_bytes,count_bytes \
        skip="$PAGE_SIZE" count="$KERNEL_SIZE" status=none 2>/dev/null |
        sha256sum | cut -d " " -f 1
}

VERIFY_BUILT_KERNEL_ARTIFACTS()
{
    local IMAGE="$KERNEL_TMP_DIR/build/out/$KERNEL_MODEL/Image"
    local VMLINUX="$KERNEL_TMP_DIR/out/vmlinux"

    [ -s "$IMAGE" ] || ABORT "Kernel build did not produce a non-empty Image."
    [ -s "$VMLINUX" ] || ABORT "Kernel build did not produce a non-empty vmlinux."
    cmp -s "$IMAGE" "$KERNEL_TMP_DIR/out/arch/arm64/boot/Image" ||
        ABORT "Packaged kernel Image does not match the Image from the current build tree."

    LOG "- Verified that the packaged Image belongs to the current kernel build tree."
}

CLEAN_KERNEL_BUILD_OUTPUTS()
{
    local KBUILD_OUT="$KERNEL_TMP_DIR/out"
    local MODEL_OUT="$KERNEL_TMP_DIR/build/out/$KERNEL_MODEL"
    local LTE_MODEL_OUT="$KERNEL_TMP_DIR/build/out/${TARGET_CODENAME}lte"

    case "$KBUILD_OUT" in
        "$OUT_DIR"/kernel_tmp-*/out) ;;
        *) ABORT "Refusing to clean unexpected kernel output path: $KBUILD_OUT" ;;
    esac
    case "$MODEL_OUT" in
        "$OUT_DIR"/kernel_tmp-*/build/out/*) ;;
        *) ABORT "Refusing to clean unexpected packaged-kernel path: $MODEL_OUT" ;;
    esac

    LOG "- Removing stale packaged-kernel outputs; preserving Kbuild objects."
    rm -rf -- "$MODEL_OUT"
    if [[ "$TARGET_CODENAME" != "r8s" ]] && [[ "$TARGET_CODENAME" != "z3s" ]]; then
        rm -rf -- "$LTE_MODEL_OUT"
    fi
    rm -f -- "$KERNEL_TMP_DIR/.unica-kernel-cache-${TARGET_CODENAME}"
}

KERNEL_CACHE_IS_VALID()
{
    local CACHE_FILE="$KERNEL_TMP_DIR/.unica-kernel-cache-${TARGET_CODENAME}"
    local BOOT_IMAGE="$KERNEL_TMP_DIR/build/out/$KERNEL_MODEL/boot.img"
    local DTBO_IMAGE="$KERNEL_TMP_DIR/build/out/$KERNEL_MODEL/dtbo.img"
    local IMAGE="$KERNEL_TMP_DIR/build/out/$KERNEL_MODEL/Image"
    local LTE_DTBO_IMAGE="$KERNEL_TMP_DIR/build/out/${TARGET_CODENAME}lte/dtbo.img"

    [ -f "$CACHE_FILE" ] || return 1
    [ "$(GET_CACHE_VALUE "$CACHE_FILE" version)" = "$KERNEL_CACHE_VERSION" ] || return 1
    [ "$(GET_CACHE_VALUE "$CACHE_FILE" key)" = "$KERNEL_CACHE_KEY" ] || return 1
    [ -s "$IMAGE" ] || return 1
    [ -s "$BOOT_IMAGE" ] || return 1
    [ -s "$DTBO_IMAGE" ] || return 1
    [ "$(GET_FILE_SHA256 "$IMAGE")" = "$(GET_CACHE_VALUE "$CACHE_FILE" image_sha256)" ] || return 1
    [ "$(GET_FILE_SHA256 "$BOOT_IMAGE")" = "$(GET_CACHE_VALUE "$CACHE_FILE" boot_sha256)" ] || return 1
    [ "$(GET_FILE_SHA256 "$DTBO_IMAGE")" = "$(GET_CACHE_VALUE "$CACHE_FILE" dtbo_sha256)" ] || return 1
    [ "$(GET_BOOT_KERNEL_SHA256 "$BOOT_IMAGE")" = "$(GET_FILE_SHA256 "$IMAGE")" ] || return 1

    if [[ "$TARGET_CODENAME" != "r8s" ]] && [[ "$TARGET_CODENAME" != "z3s" ]]; then
        [ -s "$LTE_DTBO_IMAGE" ] || return 1
        [ "$(GET_FILE_SHA256 "$LTE_DTBO_IMAGE")" = "$(GET_CACHE_VALUE "$CACHE_FILE" lte_dtbo_sha256)" ] || return 1
    fi

    VERIFY_BUILT_KERNEL_ARTIFACTS
    return 0
}

APPLY_PATCH_ONCE()
{
    local REPO="$1" PATCH="$2" LABEL="$3" STRICT="${4:-false}"

    [[ -f "$PATCH" ]] || ABORT "$LABEL: patch missing at $PATCH"

    if git -C "$REPO" apply --check "$PATCH" >/dev/null 2>&1; then
        LOG "- Applying $LABEL"
        git -C "$REPO" apply "$PATCH" || ABORT "$LABEL: git apply failed"
    elif git -C "$REPO" apply --reverse --check "$PATCH" >/dev/null 2>&1; then
        LOG "- $LABEL already applied"
    elif [[ "$STRICT" == "true" ]]; then
        ABORT "$LABEL: does not apply to $REPO"
    else
        LOGW "- $LABEL skipped (already merged or context differs in $REPO)"
    fi
}

APPLY_KERNEL_PATCHES()
{
    if [[ -d "$KERNEL_PATCH_DIR" ]]; then
        local KPATCH
        for KPATCH in "$KERNEL_PATCH_DIR"/*.patch; do
            [[ -f "$KPATCH" ]] || continue
            if [[ "$(basename "$KPATCH")" == *"kernelsu-sepolicy-fix"* ]]; then
                APPLY_PATCH_ONCE "$KERNEL_TMP_DIR/KernelSU-Next" "$KPATCH" "$(basename "$KPATCH")" "true"
            else
                APPLY_PATCH_ONCE "$KERNEL_TMP_DIR" "$KPATCH" "$(basename "$KPATCH")" "false"
            fi
        done
    fi
}

BUILD_KERNEL()
{
    local BOOT_IMAGE="$KERNEL_TMP_DIR/build/out/$KERNEL_MODEL/boot.img"
    local BUILD_MARKER="$KERNEL_TMP_DIR/.unica-kernel-build-start-${TARGET_CODENAME}"
    local DTBO_IMAGE="$KERNEL_TMP_DIR/build/out/$KERNEL_MODEL/dtbo.img"
    local IMAGE="$KERNEL_TMP_DIR/build/out/$KERNEL_MODEL/Image"
    local PARENT
    PARENT="$(pwd)"

    CLEAN_KERNEL_BUILD_OUTPUTS
    touch "$BUILD_MARKER" || return 1
    cd "$KERNEL_TMP_DIR" || return 1

    LOG "- Building kernel for ${TARGET_CODENAME}"
    if ! ./build.sh -m "$KERNEL_MODEL" -k y -r n; then
        cd "$PARENT" || return 1
        rm -f -- "$BUILD_MARKER"
        return 1
    fi

    for ARTIFACT in "$IMAGE" "$BOOT_IMAGE" "$DTBO_IMAGE"; do
        if [ ! -s "$ARTIFACT" ] || [ ! "$ARTIFACT" -nt "$BUILD_MARKER" ]; then
            cd "$PARENT" || return 1
            rm -f -- "$BUILD_MARKER"
            LOGE "Kernel build did not freshly generate ${ARTIFACT//$KERNEL_TMP_DIR\//}."
            return 1
        fi
    done

    if [ "$(GET_BOOT_KERNEL_SHA256 "$BOOT_IMAGE")" != "$(GET_FILE_SHA256 "$IMAGE")" ]; then
        cd "$PARENT" || return 1
        rm -f -- "$BUILD_MARKER"
        LOGE "boot.img does not contain the Image generated by this build."
        return 1
    fi
    VERIFY_BUILT_KERNEL_ARTIFACTS

    if [[ "$TARGET_CODENAME" != "r8s" ]] && [[ "$TARGET_CODENAME" != "z3s" ]]; then
        LOG "- Building kernel for ${TARGET_CODENAME}lte (DT overlay)"
        if ! ./build.sh -m "${TARGET_CODENAME}lte" -k n -r n -d y; then
            cd "$PARENT" || return 1
            rm -f -- "$BUILD_MARKER"
            return 1
        fi
        if [ ! -s "$KERNEL_TMP_DIR/build/out/${TARGET_CODENAME}lte/dtbo.img" ] ||
                [ ! "$KERNEL_TMP_DIR/build/out/${TARGET_CODENAME}lte/dtbo.img" -nt "$BUILD_MARKER" ]; then
            cd "$PARENT" || return 1
            rm -f -- "$BUILD_MARKER"
            LOGE "Kernel build did not freshly generate the LTE dtbo.img."
            return 1
        fi
    fi

    rm -f -- "$BUILD_MARKER"
    cd "$PARENT" || return 1

    {
        printf 'version=%s\n' "$KERNEL_CACHE_VERSION"
        printf 'key=%s\n' "$KERNEL_CACHE_KEY"
        printf 'image_sha256=%s\n' "$(GET_FILE_SHA256 "$IMAGE")"
        printf 'boot_sha256=%s\n' "$(GET_FILE_SHA256 "$BOOT_IMAGE")"
        printf 'dtbo_sha256=%s\n' "$(GET_FILE_SHA256 "$DTBO_IMAGE")"
        if [[ "$TARGET_CODENAME" != "r8s" ]] && [[ "$TARGET_CODENAME" != "z3s" ]]; then
            printf 'lte_dtbo_sha256=%s\n' "$(GET_FILE_SHA256 "$KERNEL_TMP_DIR/build/out/${TARGET_CODENAME}lte/dtbo.img")"
        fi
    } > "$KERNEL_TMP_DIR/.unica-kernel-cache-${TARGET_CODENAME}"
}

REPLACE_KERNEL_BINARIES()
{
    KERNEL_TMP_DIR="$OUT_DIR/kernel_tmp-${TARGET_PLATFORM}"

    if [[ ! -d "$KERNEL_TMP_DIR" ]]; then
        LOG "- Kernel directory missing. Cloning into $KERNEL_TMP_DIR..."
        mkdir -p -- "$OUT_DIR"
        EVAL "git clone --branch \"$EXTREMEKRNL_BRANCH\" --single-branch --recurse-submodules \"$EXTREMEKRNL_REPO\" \"$KERNEL_TMP_DIR\"" || ABORT "Clone failed"
    fi

    if [[ -d "$KERNEL_TMP_DIR/.git" ]]; then
        cd "$KERNEL_TMP_DIR" || return 1
        LOG "- Syncing source code..."
        git fetch --all
        git reset --hard FETCH_HEAD
        git submodule update --init --recursive
        cd - > /dev/null || return 1
    else
        ABORT "Directory exists but is not a git repo: $KERNEL_TMP_DIR"
    fi

    APPLY_KERNEL_PATCHES

    KERNEL_CACHE_KEY="$(GET_KERNEL_CACHE_KEY)"
    if KERNEL_CACHE_IS_VALID; then
        LOG "- Reusing cached kernel images for ${TARGET_CODENAME}"
    else
        LOG "- Starting kernel build process."
        BUILD_KERNEL || return 1
    fi

    [[ ! -d "$WORK_DIR/kernel" ]] && mkdir -p -- "$WORK_DIR/kernel"

for i in "boot" "dtbo"; do
local SRC="$KERNEL_TMP_DIR/build/out/$TARGET_CODENAME/$i.img"
if [[ -f "$SRC" ]]; then
rm -f "$WORK_DIR/kernel/$i.img"
cp -f "$SRC" "$WORK_DIR/kernel/$i.img"
else
ABORT "Artifact $i.img not found at $SRC"
fi
done
if [[ "$TARGET_CODENAME" != "r8s" ]] && [[ "$TARGET_CODENAME" != "z3s" ]]; then
local LTE_SRC="$KERNEL_TMP_DIR/build/out/${TARGET_CODENAME}lte/dtbo.img"
if [[ -f "$LTE_SRC" ]]; then
cp -f "$LTE_SRC" "$WORK_DIR/kernel/dtbo_lte.img"
fi
fi
}
# ]

REPLACE_KERNEL_BINARIES
