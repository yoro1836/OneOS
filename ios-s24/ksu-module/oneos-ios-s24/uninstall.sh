#!/system/bin/sh
# Keep the stage folder (your images live there); only drop run markers.
rm -f /data/local/tmp/oneos-ios/pacprobe.done 2>/dev/null || true
exit 0
