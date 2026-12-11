# Sourced by the tmux status scripts (tmux-claude-limits, tmux-agent-tally,
# tmux-git-status). tmux reruns a #() job on every status redraw, at most once
# a second, and agents redraw it constantly; without this each script started
# a dozen programs several times a second. A hit costs no program starts.
#
#   status_cache <name> <max age s> <key> [file...]
#     prints the saved output and returns 0 if it was saved for the same key
#     less than <max age> seconds ago and after every listed file last changed;
#     else returns 1 and status_cache_save stores the next output.
#   status_cache_save <output>
#     prints the output and saves it.
# Pure bash on purpose: no stat, no date.

status_cache() {
  local now=${EPOCHSECONDS:-0} stamp key out f
  _sc_dir=${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}/tmux-status-$UID
  _sc_file=$_sc_dir/$1 _sc_key=$3
  [ "$now" -gt 0 ] && [ -f "$_sc_file" ] || return 1
  for f in "${@:4}"; do [[ -e $f && $f -nt $_sc_file ]] && return 1; done
  { IFS= read -r stamp; IFS= read -r key; IFS= read -r -d '' out; } <"$_sc_file"
  [ "$key" = "$_sc_key" ] && [ $((now - ${stamp:-0})) -lt "$2" ] || return 1
  printf '%s' "$out"
}

status_cache_save() {
  printf '%s' "$1"
  [ -d "$_sc_dir" ] || mkdir -p -m 700 "$_sc_dir" 2>/dev/null || return 0
  printf '%s\n%s\n%s' "${EPOCHSECONDS:-0}" "$_sc_key" "$1" >"$_sc_file.$$" &&
    mv -f "$_sc_file.$$" "$_sc_file" 2>/dev/null
}
