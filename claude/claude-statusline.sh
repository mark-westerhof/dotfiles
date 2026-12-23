#!/bin/bash

input=$(cat)

# Extract data
IFS=$'\x1f' read -r model effort used tokens cache_expires five session signature < <(
  printf '%s' "$input" | jq -r '[
    .model.display_name,
    .effort.level,
    (.context_window.used_percentage | if . then floor else . end),
    .context_window.total_input_tokens,
    (.prompt_cache.expires_at | if . then floor else . end),
    (.rate_limits.five_hour.used_percentage | if . then floor else . end),
    .session_id,
    ([.rate_limits, .prompt_cache.requests, .context_window.total_input_tokens] | tojson)
  ] | map(. // "" | tostring) | join("\u001f")')

# Cache the account's 5h/7d limits for tmux (bin/ca), in the background so the
# statusline never waits on it. refreshInterval re-runs this script in idle
# sessions with their old limits, so record only when the session's data moved:
# otherwise an idle session would overwrite newer limits from an active one.
if [ -x ~/.local/bin/ca ]; then
  seen_dir=${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}/claude-statusline-$UID
  seen=$seen_dir/${session:-none}
  if [ "$(cat "$seen" 2>/dev/null)" != "$signature" ]; then
    mkdir -p "$seen_dir" && printf '%s' "$signature" > "$seen"
    (printf '%s' "$input" | ~/.local/bin/ca record statusline >/dev/null 2>&1 &)
  fi
fi

# used is a share of the auto-compact window, so the colours below follow it.
context_label="Context:"
if [ -n "$FTNT_CLAUDE_CONTEXT_WINDOW" ] && [ -n "$tokens" ] && [ -n "$used" ]; then
  used=$(( tokens * 100 / FTNT_CLAUDE_CONTEXT_WINDOW ))
  ctx_k=$(( FTNT_CLAUDE_CONTEXT_WINDOW / 1024 ))
  context_label="Context (${ctx_k}k):"
fi

# Get git branch
branch=$(git branch --show-current 2>/dev/null || echo "no-git")

# Effort level beside the model; absent on models without one. Bright from high
# up, so a costly level left on stands out.
case $effort in
  '') ;;
  high) effort=" \033[33m$effort\033[0m" ;;
  xhigh|max) effort=" \033[31m$effort\033[0m" ;;
  *) effort=" \033[2m$effort\033[0m" ;;
esac

# Build status line (using Nerd Font icons)
status="󰚩 $model$effort | 󰊢 $branch"

# Account and its 5h use, in the account's colour: "work 62%". The tag only
# shows where there is a second account (bin/ca setup); work means
# CLAUDE_CONFIG_DIR unset.
acct=''
if [ -d ~/.claude-personal ]; then
  case ${CLAUDE_CONFIG_DIR%/} in
    "$HOME/.claude-personal") acct=personal acct_colour='\033[38;2;198;120;221m' ;;
    *) acct=work acct_colour='\033[38;2;86;182;194m' ;;
  esac
fi
if [ -n "$acct" ]; then
  status="$status | ${acct_colour}${acct}${five:+ $five%}\033[0m"
elif [ -n "$five" ]; then
  status="$status | 5h $five%"
fi

if [ -n "$used" ]; then
  # Dot icons (Nerd Font octicons)
  dot_fill=$''
  dot_empty=$''

  # ANSI colors
  green='\033[32m'
  yellow='\033[33m'
  red='\033[31m'
  reset='\033[0m'

  # Calculate filled dots (out of 10)
  filled=$(( used * 10 / 100 ))
  [ "$filled" -gt 10 ] && filled=10
  unfilled=$(( 10 - filled ))

  # Pick color based on usage threshold
  if [ "$used" -le 50 ]; then
    color="$green"
  elif [ "$used" -le 75 ]; then
    color="$yellow"
  else
    color="$red"
  fi

  # Build dot string
  dots=""
  for (( i=0; i<filled; i++ )); do dots+="$dot_fill"; done
  for (( i=0; i<unfilled; i++ )); do dots+="$dot_empty"; done

  status="$status | ${context_label} ${color}${dots} $(( (${tokens:-0} + 500) / 1000 ))k${reset}"
fi

# Time left on the prompt cache. Once cold, the next message reprocesses the
# whole conversation. Needs refreshInterval to count down while idle.
if [ -n "$cache_expires" ]; then
  left=$(( cache_expires - $(date +%s) ))
  if [ "$left" -le 0 ]; then
    status="$status | \033[31mcache cold\033[0m"
  elif [ "$left" -le 600 ]; then
    status="$status | \033[33mcache $(( (left + 59) / 60 ))m\033[0m"
  else
    status="$status | \033[2mcache $(( (left + 59) / 60 ))m\033[0m"
  fi
fi

echo -e "$status"
