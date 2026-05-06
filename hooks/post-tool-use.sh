#!/bin/bash
# Hook: PostToolUse — fires after every successful tool call
# Kept minimal: just appends a timestamp for 5hr rate-limit counting.
# Goal detection lives in user-prompt-submit.sh (fires far less often).
date +%s >> /tmp/claude-5hr-log.txt
