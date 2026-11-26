#!/usr/bin/env bash
# Status line: user@host:dir  [git]  [model (effort)]  [ctx used%]  [session cost]  [cache misses]  [cache expiry]
input=$(cat)

cwd=$(echo "$input" | jq -r '.workspace.current_dir // .cwd')
case "$cwd" in
  "$HOME") shown='~' ;;
  "$HOME"/*) shown="~${cwd#"$HOME"}" ;;
  *) shown="$cwd" ;;
esac

# Original part: user@host:dir in bold green / bold blue
printf '\033[01;32m%s@%s\033[00m:\033[01;34m%s\033[00m' "$(whoami)" "$(hostname -s)" "$shown"

# (1) Git: branch + dirty/clean, silent outside a repo
if git --no-optional-locks -C "$cwd" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  branch=$(git --no-optional-locks -C "$cwd" symbolic-ref --short -q HEAD 2>/dev/null \
    || git --no-optional-locks -C "$cwd" rev-parse --short HEAD 2>/dev/null)
  if [ -n "$(git --no-optional-locks -C "$cwd" status --porcelain 2>/dev/null)" ]; then
    printf ' \033[01;33m(%s *)\033[00m' "$branch"
  else
    printf ' \033[01;36m(%s ok)\033[00m' "$branch"
  fi
fi

# (2) Model display name with effort level (effort uncolored, hidden if absent)
model=$(echo "$input" | jq -r '.model.display_name // empty')
effort=$(echo "$input" | jq -r '.effort.level // empty')
if [ -n "$model" ]; then
  printf ' \033[01;35m%s\033[00m' "$model"
  [ -n "$effort" ] && printf ' (%s)' "$effort"
fi

# (3) Context window usage
used=$(echo "$input" | jq -r '.context_window.used_percentage // empty')
if [ -n "$used" ]; then
  printf ' ctx:%.0f%%' "$used"
else
  printf ' ctx:-'
fi

# Session cost (USD), from cost.total_cost_usd
cost=$(echo "$input" | jq -r '.cost.total_cost_usd // empty')
if [ -n "$cost" ]; then
  printf ' $%.2f' "$cost"
else
  printf ' $-'
fi

# (4) Prompt cache misses, shown only when there are any.
# Uses prompt_cache.misses if provided; otherwise counts requests per session
# that wrote the cache without reading it (after the first request).
misses=$(echo "$input" | jq -r '.prompt_cache.misses // empty')
if [ -z "$misses" ]; then
  sid=$(echo "$input" | jq -r '.session_id // empty')
  usage=$(echo "$input" | jq -c '.context_window.current_usage // empty')
  if [ -n "$sid" ] && [ -n "$usage" ]; then
    state="${XDG_RUNTIME_DIR:-/tmp}/claude-statusline-miss-$sid"
    read -r last_usage count seen < <(cat "$state" 2>/dev/null | tr '|' ' ' | awk '{print $1, $2+0, $3+0}')
    count=${count:-0}; seen=${seen:-0}
    if [ "$usage" != "${last_usage:-}" ]; then
      read -r rd cr < <(echo "$usage" | jq -r '[(.cache_read_input_tokens // 0), (.cache_creation_input_tokens // 0)] | @tsv')
      [ "$seen" -gt 0 ] && [ "$rd" -eq 0 ] && [ "$cr" -gt 0 ] && count=$((count + 1))
      seen=1
      printf '%s|%s|%s' "$(echo "$usage" | tr -d ' |')" "$count" "$seen" > "$state" 2>/dev/null
    fi
    misses=$count
  fi
fi
[ -n "$misses" ] && [ "$misses" -gt 0 ] && printf ' \033[01;31mmiss:%s\033[00m' "$misses"

# (4) Cache expiry: prompt_cache.expires_at (epoch seconds) -> countdown, "cold" if past, "-" if absent
exp=$(echo "$input" | jq -r '.prompt_cache.expires_at // empty')
if [ -n "$exp" ]; then
  left=$(( ${exp%.*} - $(date +%s) ))
  if [ "$left" -gt 0 ]; then
    printf ' exp:%d:%02d' $((left / 60)) $((left % 60))
  else
    printf ' exp:cold'
  fi
else
  printf ' exp:-'
fi
