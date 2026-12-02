#!/usr/bin/env bash
# Copyright (c) 2026 At30c
# SPDX-License-Identifier: GPL-3.0-or-later

SKIPUNZIP=1

UWB_INIT="system/etc/init/init.system.uwb.rc"
UWB_JAR="system/framework/semuwb-service.jar"
UWB_CALLBACK='smali/com/samsung/android/server/uwb/UwbVendorExtensionWrapper$1.smali'
VENDOR_POLICY="etc/selinux/vendor_sepolicy.cil"
VENDOR_SEPOLICY_VERS_FILE="etc/selinux/plat_sepolicy_vers.txt"

if [ ! -f "$WORK_DIR/vendor/etc/permissions/android.hardware.uwb.xml" ]; then
    LOG "- UWB hardware declaration is not present; skipping c2s UWB compatibility"
    unset UWB_INIT UWB_JAR UWB_CALLBACK VENDOR_POLICY VENDOR_SEPOLICY_VERS_FILE
    return 0
fi

# Samsung's Android 17 framework stores its database and SCPM data in /data/uwb.
# The Android 11 c2s vendor labels that directory as uwb_data_file,
# but only granted access to the old platform_app implementation. The current
# implementation runs inside system_server, so grant the same data access to
# the versioned system_server domain exposed to this vendor policy.
if [ ! -f "$WORK_DIR/vendor/$VENDOR_POLICY" ]; then
    LOGE "File not found: /vendor/$VENDOR_POLICY"
    return 1
fi

VENDOR_SEPOLICY_VERS="30.0"
if [ -f "$WORK_DIR/vendor/$VENDOR_SEPOLICY_VERS_FILE" ]; then
    VENDOR_SEPOLICY_VERS="$(tr -d '[:space:]' < "$WORK_DIR/vendor/$VENDOR_SEPOLICY_VERS_FILE")"
fi
SYSTEM_SERVER_DOMAIN="system_server_${VENDOR_SEPOLICY_VERS//./_}"

if ! grep -q -F '(type uwb_data_file)' "$WORK_DIR/vendor/$VENDOR_POLICY"; then
    LOGE "Required c2s UWB SELinux types are not available"
    return 1
fi

if [ -f "$WORK_DIR/system/system/etc/selinux/mapping/${VENDOR_SEPOLICY_VERS}.cil" ] && \
        ! grep -q -F "(typeattributeset ${SYSTEM_SERVER_DOMAIN} (system_server))" \
            "$WORK_DIR/system/system/etc/selinux/mapping/${VENDOR_SEPOLICY_VERS}.cil"; then
    LOGE "Required c2s UWB SELinux mapping (${SYSTEM_SERVER_DOMAIN}) is not available"
    return 1
fi

LOG "- Granting ${SYSTEM_SERVER_DOMAIN} access to the legacy c2s UWB data domain"
if ! grep -q -F "(allow ${SYSTEM_SERVER_DOMAIN} uwb_data_file (dir " \
        "$WORK_DIR/vendor/$VENDOR_POLICY"; then
    printf '%s\n' \
        "(allow ${SYSTEM_SERVER_DOMAIN} uwb_data_file (dir (ioctl read write create getattr setattr lock rename open watch watch_reads add_name remove_name reparent search rmdir)))" \
        >> "$WORK_DIR/vendor/$VENDOR_POLICY"
fi
if ! grep -q -F "(allow ${SYSTEM_SERVER_DOMAIN} uwb_data_file (file " \
        "$WORK_DIR/vendor/$VENDOR_POLICY"; then
    printf '%s\n' \
        "(allow ${SYSTEM_SERVER_DOMAIN} uwb_data_file (file (ioctl read write create getattr setattr lock append map unlink rename open watch watch_reads)))" \
        >> "$WORK_DIR/vendor/$VENDOR_POLICY"
fi

# Both the c2s and older Samsung init scripts refer to /system/etc/uwb_key,
# whereas newer source firmwares (S26+) omit or alter the copy line. Ensure
# /vendor/etc/uwb_key is copied to /data/uwb/Key with proper permissions.
if [ ! -f "$WORK_DIR/system/$UWB_INIT" ]; then
    LOGE "File not found: /system/$UWB_INIT"
    return 1
fi

if [ ! -f "$WORK_DIR/vendor/etc/uwb_key" ]; then
    LOGE "File not found: /vendor/etc/uwb_key"
    return 1
fi

LOG "- Configuring the c2s UWB key source"
if grep -q -E '^[[:space:]]*copy[[:space:]]+[^[:space:]]*uwb_key[[:space:]]+/data/uwb/Key' \
        "$WORK_DIR/system/$UWB_INIT"; then
    sed -i -E 's|^([[:space:]]*copy[[:space:]]+)[^[:space:]]*uwb_key([[:space:]]+/data/uwb/Key)|\1/vendor/etc/uwb_key\2|' \
        "$WORK_DIR/system/$UWB_INIT"
elif grep -q -E 'mkdir[[:space:]]+/data/uwb/?' "$WORK_DIR/system/$UWB_INIT"; then
    sed -i -E '/mkdir[[:space:]]+\/data\/uwb\/?/a\    copy /vendor/etc/uwb_key /data/uwb/Key\n    chown system system /data/uwb/Key\n    chmod 0660 /data/uwb/Key' \
        "$WORK_DIR/system/$UWB_INIT"
else
    printf '\non post-fs-data\n    mkdir /data/uwb/ 775 system system encryption=None\n    copy /vendor/etc/uwb_key /data/uwb/Key\n    chown system system /data/uwb/Key\n    chmod 0660 /data/uwb/Key\n' \
        >> "$WORK_DIR/system/$UWB_INIT"
fi

if ! grep -q -E 'copy[[:space:]]+/vendor/etc/uwb_key[[:space:]]+/data/uwb/Key' \
        "$WORK_DIR/system/$UWB_INIT"; then
    LOGE "Could not configure the c2s UWB key source"
    return 1
fi

if ! grep -q -F 'restorecon_recursive /data/uwb' \
        "$WORK_DIR/system/$UWB_INIT"; then
    sed -i -E '/mkdir[[:space:]]+\/data\/uwb\/?/a\    restorecon_recursive /data/uwb' \
        "$WORK_DIR/system/$UWB_INIT"
fi

# A failed SamsungExtension construction must never leave an unguarded OEM
# callback capable of killing system_server.
if [ ! -f "$WORK_DIR/system/$UWB_JAR" ]; then
    LOGE "File not found: /system/$UWB_JAR"
    return 1
fi

DECODE_APK "system" "$UWB_JAR" || return 1

UWB_CALLBACK_PATH="$APKTOOL_DIR/system/${UWB_JAR//system\//}/$UWB_CALLBACK"
if [ ! -f "$UWB_CALLBACK_PATH" ]; then
    LOGE "Required Samsung UWB smali files were not found in /system/$UWB_JAR"
    return 1
fi

if grep -q -F ':cond_unica_no_device_listener' "$UWB_CALLBACK_PATH"; then
    LOG "- UWB null-listener callback guard is already present; skipping"
else
    LOG "- Guarding c2s UWB notifications received without a device listener"

    if ! awk '
        /^\.method public onDeviceStatusNotificationReceived\(Landroid\/os\/PersistableBundle;\)V$/ {
            in_method = 1
        }

        in_method && /-\$\$Nest\$fgetmDeviceNotification/ {
            waiting_result = 1
        }

        in_method && waiting_result && /^[ \t]*move-result-object v1[ \t]*$/ {
            print
            print ""
            print "    if-eqz v1, :cond_unica_no_device_listener"
            waiting_result = 0
            inserted_guard = 1
            next
        }

        in_method && inserted_guard && /^[ \t]*return-void[ \t]*$/ && !inserted_label {
            print "    :cond_unica_no_device_listener"
            inserted_label = 1
        }

        { print }

        in_method && /^\.end method$/ {
            in_method = 0
        }

        END {
            if (!inserted_guard || !inserted_label) exit 42
        }
    ' "$UWB_CALLBACK_PATH" > "$UWB_CALLBACK_PATH.tmp"; then
        rm -f "$UWB_CALLBACK_PATH.tmp"
        LOGE "Could not add the UWB callback guard in /system/$UWB_JAR/$UWB_CALLBACK"
        return 1
    fi

    mv -f "$UWB_CALLBACK_PATH.tmp" "$UWB_CALLBACK_PATH"
fi

unset UWB_INIT UWB_JAR UWB_CALLBACK VENDOR_POLICY VENDOR_SEPOLICY_VERS_FILE VENDOR_SEPOLICY_VERS SYSTEM_SERVER_DOMAIN UWB_CALLBACK_PATH
