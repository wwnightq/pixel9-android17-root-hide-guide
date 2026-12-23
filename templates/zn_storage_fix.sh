#!/system/bin/sh
# Bind-mount /mnt/user/0 onto /storage inside Zygisk Next's zn-nsdaemon-zygote
# on Android 17 Canary (SDK 37), where FORCE_DENYLIST_UNMOUNT runs after
# Zygote::MountEmulatedStorage and leaves Play Store without /storage/emulated/0.

(
    tries=0
    while [ "$tries" -lt 120 ]; do
        NSPID=$(pidof zn-nsdaemon-zygote)
        if [ -n "$NSPID" ] && [ -d /mnt/user/0/emulated ]; then
            if ! grep -q " /storage " "/proc/$NSPID/mountinfo" 2>/dev/null; then
                nsenter -t "$NSPID" -m -- /system/bin/mount --rbind /mnt/user/0 /storage
                am force-stop com.android.vending >/dev/null 2>&1 || true
            fi
            break
        fi
        sleep 1
        tries=$((tries + 1))
    done
) &

true
