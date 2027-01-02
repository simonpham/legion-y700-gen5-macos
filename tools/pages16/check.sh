#!/bin/bash
# In the tablet's macOS: what has to be right with programs' pages of 16 KiB (BACKLOG 235). One line each.
cd ~/.y700/small || exit 1
say() { printf '%-34s %s\n' "$1" "$2"; }
say "page size" "$(getconf PAGESIZE) / $(sysctl -n hw.pagesize) / vm_stat: $(vm_stat | head -1 | grep -o 'page size of [0-9]* bytes')"
say "memory" "$(sysctl -n hw.memsize) bytes, pages $(sysctl -n vm.pages 2>/dev/null)"
a=$(ls -d ~/.sofluffy/lumide/agents/claude-acp/claude-agent-acp 2>/dev/null)
for i in 1 2 3; do out=$("$a" --version 2>&1 | head -1 | cut -c1-90); say "Claude's agent, start $i" "${PIPESTATUS[0]} $out"; done
"$a" --version > /dev/null 2>&1; say "its exit code" "$?"
for t in ssbs "badpointer" chaintest argwrite "stagein" "instancesteps" "bytewrites" cluster; do
  s=$(date +%s); out=$(perl -e 'alarm 120; exec @ARGV' ./$t 2>&1); rc=$?; say "$t" "exit $rc, $(( $(date +%s) - s )) s: $(tail -1 <<< "$out" | cut -c1-120)"; done
vm_stat | sed -n 2,8p
