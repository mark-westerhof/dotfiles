#!/bin/bash

input=$(cat)

# Cache the account's 5h/7d limits for tmux (bin/ca), in the background so the
# statusline never waits on it.
if [ -x ~/.local/bin/ca ]; then
  (printf '%s' "$input" | ~/.local/bin/ca record statusline >/dev/null 2>&1 &)
fi

# Extract data
model=$(echo "$input" | jq -r '.model.display_name')
used=$(echo "$input" | jq -r '.context_window.used_percentage // empty')
context_size=$(echo "$input" | jq -r '.context_window.context_window_size // empty')

context_label="Context:"
if [ -n "$FTNT_CLAUDE_CONTEXT_WINDOW" ] && [ -n "$context_size" ] && [ -n "$used" ]; then
  used=$(( used * context_size / FTNT_CLAUDE_CONTEXT_WINDOW ))
  ctx_k=$(( FTNT_CLAUDE_CONTEXT_WINDOW / 1024 ))
  context_label="Context (${ctx_k}k):"
fi

# Get git branch
branch=$(git branch --show-current 2>/dev/null || echo "no-git")

# Build status line (using Nerd Font icons)
status="󰚩 $model | 󰊢 $branch"

# Account and its 5h use, in the account's colour: "work 62%". The tag only
# shows where there is a second account (bin/ca setup); work means
# CLAUDE_CONFIG_DIR unset.
five=$(echo "$input" | jq -r '.rate_limits.five_hour.used_percentage // empty | floor')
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

  status="$status | ${context_label} ${color}${dots} ${used}%${reset}"
fi

echo -e "$status"
