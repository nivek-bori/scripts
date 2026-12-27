#!/bin/zsh

# @raycast.schemaVersion 1
# @raycast.title Transcribe Video
# @raycast.mode compact
# @raycast.icon 📝
# @raycast.packageName Whisper Tools
# @raycast.argument1 {"type":"text","placeholder":"Video or audio path, or Finder selection","optional":true}
# @raycast.description Creates a plain-text transcript and reveals it in Finder.

fail() { print -r -- "$*"; return 1; }

subs="${0:A:h:h}/bin/subs"
(( $# <= 1 )) || { fail "Supply one video or audio path, or leave it blank for the Finder selection."; exit 2; }
filepath=${1:-}

files=()
if [[ -n $filepath ]]; then
  case "$filepath" in
    /*) files=("$filepath") ;;
    '~/'*) files=("$HOME/${filepath#\~/}") ;;
    '$HOME/'*) files=("$HOME/${filepath#\$HOME/}") ;;
    *) files=("$HOME/$filepath") ;;
  esac
else
  # NUL separators preserve Finder paths containing spaces, commas, or newlines.
  selection=$(/usr/bin/osascript <<'APPLESCRIPT'
set paths to ""
tell application "Finder"
    repeat with selectedItem in (get selection)
        set paths to paths & (POSIX path of (selectedItem as alias)) & (character id 0)
    end repeat
end tell
return paths
APPLESCRIPT
  ) || { fail "Could not read the Finder selection."; exit 1; }
  if [[ -z $selection ]]; then
    fail "Select one or more videos or audio files in Finder, or enter a path."
    exit 1
  fi
  files=("${(@0)${selection%$'\0'}}")
fi

check_destination() {
  local destination=$1 item
  if [[ -d $destination && ! -L $destination ]]; then
    fail "Output path is a directory: $destination"
    return 1
  fi
  for item in "${protected_paths[@]}"; do
    if [[ $destination == "$item" || $destination -ef $item ]]; then
      fail "Output conflicts with another file in this batch: $destination"
      return 1
    fi
  done
}

transcribe_text() (
  local input=$1 output=$2 work vtt text
  [[ -f $input && -r $input ]] || { fail "Cannot read: $input"; return 1; }
  check_destination "$output" || return 1

  work=$(/usr/bin/mktemp -d "${input:h}/.whisper-raycast.XXXXXXXX") || return 1
  trap '/bin/rm -rf -- "$work"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  /bin/ln -s -- "$input" "$work/source" || return 1

  vtt="$work/source.vtt"
  text="$work/transcript.txt"
  if ! "$subs" --vtt -- "$work/source" > "$work/subs.log" 2>&1 || [[ ! -s $vtt ]]; then
    /usr/bin/tail -n 8 "$work/subs.log" >&2
    fail "Transcription failed: $input"
    return 1
  fi
  /usr/bin/awk '
    /^[0-9][0-9]:[0-9][0-9]:[0-9][0-9][,.][0-9][0-9][0-9] --> / { span = substr($1, 1, 8) " - " substr($3, 1, 8); next }
    /^WEBVTT/ || /^[[:space:]]*$/ { next }
    { sub(/^[[:space:]]+/, ""); print "[" span "] " $0 }
  ' "$vtt" > "$text" || return 1
  [[ -s $text ]] || { fail "No transcript text produced: $input"; return 1; }
  /bin/mv -fh -- "$text" "$output" && [[ ! -e $text && -s $output ]] ||
    { fail "Could not save: $output"; return 1; }
  /usr/bin/open -R "$output" || { fail "Saved transcript, but could not reveal it in Finder: $output"; return 1; }
)

result=0
completed=0
protected_paths=("${files[@]}")
for file in "${files[@]}"; do
  stem="${file:h}/${${file:t}:r}"
  transcript="${stem}_transcript.txt"
  transcribe_text "$file" "$transcript" 2>&1
  case $? in
    0) (( completed += 1 )); protected_paths+=("$transcript") ;;
    130) exit 130 ;;
    143) exit 143 ;;
    *) result=1 ;;
  esac
done
if (( result )); then
  print -r -- "Transcribed $completed of $#files files."
elif (( completed == 1 )); then
  print -r -- "Saved ${${files[1]:t}:r}_transcript.txt and revealed it in Finder."
else
  print -r -- "Saved and revealed $completed transcripts in Finder."
fi
exit "$result"
