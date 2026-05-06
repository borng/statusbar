#!/bin/bash
# Hook: UserPromptSubmit — fires on every user prompt submission
# Duty: Detect session goal from prompt via keyword matching
#
# Updates goal on every prompt — reflects what the user is asking for NOW.
# Input: JSON on stdin with session_id, prompt, etc.
# Must exit 0

input=$(cat)
session_id=$(echo "$input" | jq -r '.session_id // empty' 2>/dev/null)
prompt=$(echo "$input" | jq -r '.prompt // empty' 2>/dev/null)

[ -z "$session_id" ] && exit 0

goal_file="/tmp/claude-goal-${session_id}.txt"

# Lowercase the prompt for matching
lc=$(echo "$prompt" | tr '[:upper:]' '[:lower:]')

# Keyword → icon mapping (ordered by specificity)
goal=""
case 1 in
  # deploy/ship/release
  $(echo "$lc" | grep -qE '\b(deploy|ship|release|publish|push to prod)\b' && echo 1))
    goal="🚀" ;;
  # test/playwright/jest
  $(echo "$lc" | grep -qE '\b(test|playwright|jest|spec|cypress|vitest|pytest)\b' && echo 1))
    goal="🧪" ;;
  # debug/fix/bug
  $(echo "$lc" | grep -qE '\b(debug|fix|bug|error|broken|crash|issue|diagnose)\b' && echo 1))
    goal="🔍" ;;
  # performance
  $(echo "$lc" | grep -qE '\b(perf|optimize|speed|slow|latency|profil|benchmark)\b' && echo 1))
    goal="⚡" ;;
  # refactor/clean
  $(echo "$lc" | grep -qE '\b(refactor|clean|rename|reorganize|restructure|simplif)\b' && echo 1))
    goal="🔧" ;;
  # research/explore
  $(echo "$lc" | grep -qE '\b(research|explore|find|search|investigate|understand|learn|how does)\b' && echo 1))
    goal="🔬" ;;
  # build/create/implement/add (broad — last resort)
  $(echo "$lc" | grep -qE '\b(build|create|implement|add|make|write|develop|feature)\b' && echo 1))
    goal="🏗️" ;;
esac

if [ -n "$goal" ]; then
  echo "$goal" > "$goal_file"
fi

exit 0
