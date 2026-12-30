#!/bin/bash
set -euo pipefail
umask 077

state_dir="$HOME/Library/Application Support/Raycast Lid Sleep"
deadline_file="$state_dir/sleep-deadline"
pid_file="${TMPDIR:-/tmp}/raycast-coffee-caffeinate.pid"
duration=0
mode=${1:-}

case "$mode" in
  1|display)
    if [[ -n "${2:-}" || -n "${3:-}" ]]; then
      hours=${2:-0}
      minutes=${3:-0}
      if [[ ! "$hours" =~ ^[0-9]{1,9}$ || ! "$minutes" =~ ^[0-9]{1,9}$ ]]; then
        echo 'Enter whole numbers for Hours and Minutes.'
        exit 2
      fi
      duration=$((10#$hours * 3600 + 10#$minutes * 60))
      if (( duration == 0 )); then
        echo 'Enter a positive duration, or leave both fields blank.'
        exit 2
      fi
      if (( duration > 2147483647 )); then
        echo 'The duration exceeds the macOS timer limit.'
        exit 2
      fi
    fi
    if [[ "$mode" == display ]]; then
      if (( duration == 0 )); then
        echo 'Enter at least one minute.'
        exit 2
      fi
      success_message="Keeping Mac awake for $((duration / 3600))h $((duration / 60 % 60))m."
    else
      success_message='Sleep prevented until stopped.'
      service="gui/$(/usr/bin/id -u)/com.nivekbori.raycast.lid-sleep"
      if ! /bin/launchctl kickstart -p "$service" >/dev/null 2>&1; then
        echo 'The brightness watcher is unavailable. Run install.sh from raycast/sleep.'
        exit 1
      fi
    fi
    ;;
  0)
    success_message='Normal macOS sleep policy restored.'
    ;;
  *)
    echo 'Expected 0, 1, or display.' >&2
    exit 2
    ;;
esac

/bin/mkdir -p "$state_dir"
exec 9>>"$state_dir/sleep-deadline.lock"
if ! /usr/bin/lockf -t 10 9; then
  echo 'Another sleep command is running. Try again in a moment.'
  exit 1
fi

previous_pid=''
if [[ -f "$pid_file" ]]; then previous_pid=$(<"$pid_file"); fi
stop_previous_timer() {
  local pid=${1:-$previous_pid}
  [[ $pid =~ ^[1-9][0-9]*$ ]] || return 0
  local command
  command=$(/bin/ps -ww -o command= -p "$pid") || return 0
  if [[ $command =~ ^/usr/bin/caffeinate\ (-(dims|ims)(\ -t\ [0-9]+)?|-i\ -t\ [0-9]+)$ ]]; then
    kill "$pid" 2>/dev/null || true
  fi
}

read_setting() {
  /usr/bin/pmset -g | /usr/bin/awk '$1 == "SleepDisabled" { print $2 }'
}

write_deadline() {
  if [[ -z "$1" ]]; then
    /bin/rm -f "$deadline_file"
    return
  fi

  local temporary_file
  temporary_file=$(/usr/bin/mktemp "$state_dir/.sleep-deadline.XXXXXX") || return
  if printf '%s\n' "$1" > "$temporary_file" && /bin/mv -f "$temporary_file" "$deadline_file"; then
    return 0
  fi
  /bin/rm -f "$temporary_file"
  return 1
}

change_setting() {
  /usr/bin/sudo -n -- /usr/bin/pmset -a disablesleep "$1" 2>/dev/null ||
    /usr/bin/osascript -e "do shell script \"/usr/bin/pmset -a disablesleep $1\" with administrator privileges"
}

verify_setting() {
  local attempt
  for ((attempt = 0; attempt < 20; attempt++)); do
    if [[ "$(read_setting)" == "$1" ]]; then return 0; fi
    /bin/sleep 0.1
  done
  return 1
}

pause_media() {
  /usr/bin/osascript -l JavaScript >/dev/null 2>&1 <<'JXA'
ObjC.import('Foundation')
if (!$.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework').load) throw new Error('MediaRemote')
ObjC.bindFunction('MRMediaRemoteSendCommand', ['bool', ['int', 'id']])
$.MRMediaRemoteSendCommand(1, $())
JXA
}

lid_closed() {
  /usr/sbin/ioreg -r -k AppleClamshellState -d 4 | /usr/bin/awk '/"AppleClamshellState" =/ { closed = $NF == "Yes" } END { exit !closed }'
}

watch_lid() {
  local pid=$1 was_closed=0
  trap '' HUP
  if lid_closed; then was_closed=1; fi
  while [[ -f "$pid_file" && "$(<"$pid_file")" == "$pid" ]] && kill -0 "$pid" 2>/dev/null; do
    if ! lid_closed; then
      was_closed=0
    elif (( !was_closed )); then
      was_closed=1
      pause_media || true
    fi
    /bin/sleep 1
  done
}

timer_running() {
  local command
  command=$(/bin/ps -ww -o command= -p "$new_pid") || return 1
  [[ "$command" == "/usr/bin/caffeinate ${args[*]}" ]] && kill -0 "$new_pid" 2>/dev/null
}

previous_setting=$(read_setting)
if [[ "$previous_setting" != 0 && "$previous_setting" != 1 ]]; then
  echo 'Could not read the macOS sleep setting.'
  exit 1
fi
previous_deadline=''
if [[ -f "$deadline_file" ]]; then previous_deadline=$(<"$deadline_file"); fi
policy_attempted=0
deadline_changed=0
new_pid=''
pending_file=''
rollback() {
  local status=$?
  if (( policy_attempted )) && [[ "$(read_setting)" != "$previous_setting" ]]; then
    if ! change_setting "$previous_setting" || ! verify_setting "$previous_setting"; then
      echo 'Could not restore the previous macOS sleep setting; the previous session metadata was retained.' >&2
      status=1
    fi
  fi
  if (( deadline_changed )) && ! write_deadline "$previous_deadline"; then
    echo 'Could not restore the previous sleep deadline.' >&2
    status=1
  fi
  if [[ -n "$new_pid" ]]; then stop_previous_timer "$new_pid"; fi
  if [[ -n "$pending_file" ]]; then /bin/rm -f "$pending_file"; fi
  exit "$status"
}
trap rollback EXIT

if [[ "$mode" != 0 ]]; then
  pending_file=$(/usr/bin/mktemp "$pid_file.XXXXXX")
  args=(-ims)
  if [[ "$mode" == display ]]; then args=(-i); fi
  if (( duration > 0 )); then args+=(-t "$duration"); fi
  /usr/bin/nohup /usr/bin/caffeinate "${args[@]}" 9>&- </dev/null >/dev/null 2>&1 &
  new_pid=$!
  printf '%s\n' "$new_pid" > "$pending_file"
  started=0
  for ((attempt = 0; attempt < 20; attempt++)); do
    /bin/sleep 0.05
    if timer_running; then started=1; break; fi
    if ! kill -0 "$new_pid" 2>/dev/null; then break; fi
  done
  if (( !started )); then
    echo 'Could not start the keep-awake timer (nohup/caffeinate).'
    exit 1
  fi
fi

target_setting=0
if [[ "$mode" == 1 ]]; then target_setting=1; fi

if [[ "$mode" == 1 ]] && (( duration > 0 )); then
  if ! /usr/bin/sudo -n -k -l -- /usr/bin/pmset -a disablesleep 0 >/dev/null 2>&1; then
    echo 'A timer requires passwordless permission to allow sleep.'
    exit 1
  fi
  if ! deadline=$("$state_dir/lid-watcher" --deadline-after "$duration" 2>/dev/null); then
    echo 'Update the brightness watcher with install.sh to use a timer.'
    exit 1
  fi

  deadline_changed=1
  write_deadline "$deadline"
  policy_attempted=1
  if ! /usr/bin/sudo -n -k -- /usr/bin/pmset -a disablesleep 1; then
    echo 'A timer requires passwordless permission to prevent sleep.'
    exit 1
  fi
  success_message="Sleep prevented for $((duration / 3600))h $((duration / 60 % 60))m."
elif [[ "$previous_setting" != "$target_setting" ]]; then
  policy_attempted=1
  if ! change_setting "$target_setting"; then
    echo 'Could not change the macOS sleep setting.'
    exit 1
  fi
fi

if ! verify_setting "$target_setting"; then
  echo "Could not verify SleepDisabled=$target_setting with pmset."
  exit 1
fi
if [[ "$mode" != 0 ]] && ! timer_running; then
  echo 'The keep-awake timer exited before the session could be started.'
  exit 1
fi
media_warning=''
if [[ "$mode" == display ]] && ! pause_media; then
  media_warning=' Could not pause media.'
fi
if [[ "$mode" == display ]] && ! /usr/bin/pmset displaysleepnow; then
  echo 'macOS could not put the display to sleep.'
  exit 1
fi

if [[ "$mode" != 1 ]] || (( duration == 0 )); then
  deadline_changed=1
  write_deadline ''
fi
if [[ "$mode" == 0 ]]; then
  /bin/rm -f "$pid_file"
else
  /bin/mv -f "$pending_file" "$pid_file"
fi
trap - EXIT
stop_previous_timer
/bin/rm -f "$state_dir/phone-sleep-enabled" "$state_dir/phone-sleep-owned"
if [[ "$mode" == 1 ]]; then
  watch_lid "$new_pid" 9>&- </dev/null >/dev/null 2>&1 &
fi
echo "$success_message$media_warning"
