#!/bin/bash
# Shows the folder mounted on /shared in Android, as /sdcard/Shared.
#
#   folder of the server -> diod (9p server, here) -> 9p mount in Android -> apps
#
# Runs for as long as the container: Android loses the mount at each reboot, and
# it has to be told about the changes made on the server. Nothing here can stop
# Android from starting; without a mount on /shared the script ends at once.

SHARED=/shared
FILES=/opt/shared-folder
PORT=5640
GUEST=/data/media/0/Shared

log() { echo "Shared folder: $*"; }
in_android() { timeout "${LIMIT:-30}" adb shell "$@" 2>&1 </dev/null; }

if ! mountpoint -q "$SHARED"; then
  log "off, nothing is mounted on $SHARED."
  exit 0
fi

# Everything is done on the server as the owner of the folder.
OWNER_UID=$(stat -c %u "$SHARED")
OWNER_GID=$(stat -c %g "$SHARED")

server=
start_server() {
  [ -n "$server" ] && kill -0 "$server" 2>/dev/null && return
  # diod wants a user name, and the owner has none in the container.
  getent passwd "$OWNER_UID" >/dev/null ||
    echo "shared-$OWNER_UID:x:$OWNER_UID:$OWNER_GID::/:/usr/sbin/nologin" >> /etc/passwd
  diod --foreground --no-auth --allsquash --squashuser "$(getent passwd "$OWNER_UID" | cut -d: -f1)" \
    --listen "127.0.0.1:$PORT" --export "$SHARED" --logdest stderr &
  server=$!
}

# booting, unmounted, broken (the server was restarted) or mounted
state() {
  LIMIT=20 in_android "
    [ \"\$(getprop sys.boot_completed)\" = 1 ] || { echo booting; exit; }
    grep -q ' $GUEST 9p ' /proc/mounts || { echo unmounted; exit; }
    [ \$(id -u) = 0 ] && [ ! -d $GUEST/. ] && { echo broken; exit; }
    echo mounted" | tr -d '\r'
}

# Prints the reason when it fails, and maybe a "note: ..." when it works.
mount_in_android() {
  timeout 30 adb root >/dev/null 2>&1
  timeout 30 adb wait-for-device
  local tmp=/data/local/tmp/shared-folder
  in_android "mkdir -p $tmp" >/dev/null
  timeout 30 adb push "$FILES/modules/9pnet.ko" "$FILES/modules/9p.ko" "$FILES/magiskpolicy" "$tmp/" >/dev/null 2>&1 ||
    { echo "cannot copy the kernel modules to Android"; return 1; }
  in_android "
    exec 2>&1
    fail() { echo \"\$1\"; exit 1; }
    cd $tmp || fail 'cannot copy the kernel modules to Android'
    for m in 9pnet 9p; do
      [ -d /sys/module/\$m ] || insmod \$m.ko || fail \"this kernel (\$(uname -r)) refuses the module \$m\"
    done

    # The server asks for no password: keep the apps (any uid but root) away from
    # it. Not \"! --uid-owner 0\", which also stops the kernel's own connection.
    guard='OUTPUT -d 10.0.2.2 -p tcp --dport $PORT -m owner --uid-owner 1-4294967294 -j REJECT'
    iptables -C \$guard 2>/dev/null || iptables -I \$guard || fail 'cannot protect the server from the apps'

    # Take the emulator's own network card rather than the Wi-Fi, which can be
    # switched off in Android and is not there yet right after the boot.
    if ip link show radio0 >/dev/null 2>&1; then
      ip route replace 10.0.2.2 dev radio0 table $PORT
      ip rule del pref $PORT 2>/dev/null
      ip rule add pref $PORT to 10.0.2.2 lookup $PORT
    fi

    # What SELinux needs: the kernel uses the connection, the mount carries the
    # label of the internal storage, the media provider writes to it.
    chmod 755 magiskpolicy
    ./magiskpolicy --live \
      'allow kernel kernel tcp_socket { read write getattr getopt setopt shutdown }' \
      'allow media_rw_data_file media_rw_data_file filesystem associate' \
      'typeattribute mediaprovider_app mlstrustedsubject' || fail 'cannot add the SELinux rules'

    while grep -q ' $GUEST 9p ' /proc/mounts; do umount -l $GUEST || break; done
    # Closed to everybody while nothing is mounted: a file saved there would
    # stay in Android, hidden by the next mount.
    [ -d $GUEST ] || mkdir -m 0 $GUEST || fail 'cannot create $GUEST'
    [ -z \"\$(ls -A $GUEST)\" ] || echo 'note: /sdcard/Shared already had files in Android, they are hidden while the folder is shared'
    # The files have to belong to the media provider, which serves /sdcard to
    # the apps: only the owner of a file can set its date.
    owner=\$(stat -c %u /data/data/com.android.providers.media.module 2>/dev/null ||
      stat -c %u /data/data/com.google.android.providers.media.module 2>/dev/null) || fail 'cannot find the media provider'
    mount -t 9p -o trans=tcp,port=$PORT,version=9p2000.L,uname=root,aname=$SHARED,access=any,dfltuid=\$owner,dfltgid=1023,msize=65512,cache=mmap,context=u:object_r:media_rw_data_file:s0,noatime,nosuid,nodev,noexec 10.0.2.2 $GUEST ||
      fail 'cannot mount the folder in Android'
    cd /; rm -r $tmp
    echo 2 > /proc/sys/vm/drop_caches"
}

# Android remembers the files it has seen and does not notice what happens on
# the server. For each changed path: forget what it remembers if that is wrong,
# then update the media library (photos, videos, music). "" is the whole folder.
refresh_android() {
  printf '%s\n' "$@" | timeout 600 adb shell "
    changed=\$(cat)
    printf '%s\n' \"\$changed\" | while IFS= read -r f; do
      [ \"\$(stat -c '%s %y' \"$GUEST/\$f\" 2>/dev/null)\" = \"\$(stat -c '%s %y' \"/mnt/user/0/emulated/0/Shared/\$f\" 2>/dev/null)\" ] ||
        { echo 2 > /proc/sys/vm/drop_caches; break; }
    done
    printf '%s\n' \"\$changed\" | while IFS= read -r f; do
      content call --uri content://media --method scan_file --arg \"/storage/emulated/0/Shared\${f:+/\$f}\" </dev/null
    done" >/dev/null 2>&1
}

watcher=
start_watcher() {
  # One line per change: events, "|", path. Reading it is also the pause of the main loop.
  exec 3< <(exec inotifywait --monitor --recursive --quiet --format '%e|%w%f' \
    -e close_write -e create -e delete -e moved_to -e moved_from "$SHARED")
  watcher=$!
}

# Waits up to 3 seconds for changes and collects those that come together.
declare -A changes
wait_for_changes() {
  local line path wait=3 end=$((SECONDS + 10))
  while [ $SECONDS -lt $end ]; do
    IFS= read -r -t "$wait" -u 3 line || break
    wait=1
    path=${line#*|}
    # A new file is still being written, its close_write comes later.
    case "${line%%|*}" in CREATE) continue ;; esac
    path=${path#"$SHARED"/}
    [ -n "$path" ] && changes[$path]=1
  done
  if [ -n "$watcher" ] && ! kill -0 "$watcher" 2>/dev/null; then
    log "cannot watch the folder (see the line above; if it is about watches, raise fs.inotify.max_user_watches on the server)." \
      "Files work, but the changes made on the server reach Android only after a restart."
    watcher=
  fi
  [ -n "$watcher" ] || sleep 3
}

trap 'kill $server $watcher 2>/dev/null' EXIT
trap 'exit 143' TERM INT
start_server
start_watcher
failing_since=
logged=
retry_at=0
while true; do
  wait_for_changes
  [ -f /data/.first-boot-done ] || continue
  start_server
  case "$(state)" in
    mounted)
      if [ ${#changes[@]} -gt 20 ]; then
        changes=()
        refresh_android ""
      elif [ ${#changes[@]} -gt 0 ]; then
        batch=("${!changes[@]}")
        changes=()
        refresh_android "${batch[@]}"
      fi
      ;;
    unmounted | broken)
      [ $SECONDS -ge $retry_at ] || continue
      if output=$(mount_in_android | tr -d '\r'; exit "${PIPESTATUS[0]}"); then
        log "ready, $SHARED is /sdcard/Shared in Android (files belong to uid $OWNER_UID, gid $OWNER_GID)."
        grep '^note: ' <<< "$output" | while read -r line; do log "$line"; done
        failing_since=
        logged=
        changes=()
        refresh_android ""
      else
        # Right after the boot Android often has no network yet: only a failure
        # that lasts is worth a line, once.
        : "${failing_since:=$SECONDS}"
        if [ $((SECONDS - failing_since)) -ge 60 ] && [ "$output" != "$logged" ]; then
          log "NOT AVAILABLE: $(paste -sd ' ' <<< "${output:-Android does not answer}"). Android works without it; trying again."
          logged=$output
        fi
        retry_at=$((SECONDS + 10))
      fi
      ;;
  esac
done
