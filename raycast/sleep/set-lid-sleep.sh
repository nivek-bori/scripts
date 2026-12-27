#!/bin/bash
set -euo pipefail
umask 077

state_dir="$HOME/Library/Application Support/Raycast Lid Sleep"
deadline_file="$state_dir/sleep-deadline"
pid_file="${TMPDIR:-/tmp}/raycast-coffee-caffeinate.pid"
duration=0

case "${1:-}" in
  1)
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
    success_message='Sleep prevented until stopped.'
    service="gui/$(/usr/bin/id -u)/com.nivekbori.raycast.lid-sleep"
    if ! /bin/launchctl kickstart -p "$service" >/dev/null 2>&1; then
      echo 'The brightness watcher is unavailable. Run install.sh from raycast/sleep.'
      exit 1
    fi
    ;;
  0)
    success_message='Normal macOS sleep policy restored.'
    ;;
  *)
    echo 'Expected 0 or 1 for disablesleep.' >&2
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
  [[ $previous_pid =~ ^[1-9][0-9]*$ ]] || return 0
  local command
  command=$(/bin/ps -ww -o command= -p "$previous_pid") || return 0
  if [[ $command =~ ^/usr/bin/caffeinate\ -(dims|ims)(\ -t\ [0-9]+)?$ ]]; then
    kill "$previous_pid" 2>/dev/null || true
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

if [[ "$1" == 1 ]]; then
  # Stage the replacement while the old session and its deadline are still valid.
  pending_file=$(/usr/bin/mktemp "$pid_file.XXXXXX")
  new_pid=''
  trap '[[ -z "$new_pid" ]] || kill "$new_pid" 2>/dev/null || true; /bin/rm -f "$pending_file"' EXIT
  args=(-ims)
  if (( duration > 0 )); then args+=(-t "$duration"); fi
  /usr/bin/nohup /usr/bin/caffeinate "${args[@]}" 9>&- </dev/null >/dev/null 2>&1 &
  new_pid=$!
  printf '%s\n' "$new_pid" > "$pending_file"
fi

if (( duration > 0 )); then
  if ! /usr/bin/sudo -n -k -l -- /usr/bin/pmset -a disablesleep 0 >/dev/null 2>&1; then
    echo 'A timer requires passwordless permission to allow sleep.'
    exit 1
  fi
  if ! deadline=$("$state_dir/lid-watcher" --deadline-after "$duration" 2>/dev/null); then
    echo 'Update the brightness watcher with install.sh to use a timer.'
    exit 1
  fi

  previous_deadline=''
  if [[ -f "$deadline_file" ]]; then previous_deadline=$(<"$deadline_file"); fi
  # Record the reset before enabling the override so a stopped command can still expire.
  write_deadline "$deadline"
  if ! /usr/bin/sudo -n -k -- /usr/bin/pmset -a disablesleep 1; then
    write_deadline "$previous_deadline"
    echo 'A timer requires passwordless permission to prevent sleep.'
    exit 1
  fi
  success_message="Sleep prevented for $((duration / 3600))h $((duration / 60 % 60))m."
elif [[ "$(read_setting)" != "$1" ]] &&
     ! /usr/bin/sudo -n -- /usr/bin/pmset -a disablesleep "$1" 2>/dev/null &&
     ! /usr/bin/osascript -e "do shell script \"/usr/bin/pmset -a disablesleep $1\" with administrator privileges"; then
  echo 'Could not change the macOS sleep setting.'
  exit 1
fi

for ((attempt = 0; attempt < 20; attempt++)); do
  if [[ "$(read_setting)" == "$1" ]]; then
    /bin/rm -f "$state_dir/phone-sleep-enabled" "$state_dir/phone-sleep-owned"
    if (( duration == 0 )); then write_deadline ''; fi
    if [[ "$1" == 1 ]]; then
      /bin/mv -f "$pending_file" "$pid_file"
      trap - EXIT
    else
      /bin/rm -f "$pid_file"
    fi
    stop_previous_timer
    echo "$success_message"
    exit 0
  fi
  /bin/sleep 0.1
done

echo "Could not verify SleepDisabled=$1 with pmset."
exit 1
