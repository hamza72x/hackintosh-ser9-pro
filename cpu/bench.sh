#!/bin/bash
# CPU benchmark with tools macOS ships (LibreSSL): SHA-256 and AES-256-CBC throughput on 8 KB blocks.
# single thread: best of 3 runs (a run can land on a 3.3 GHz Zen 5c core); all threads: 24 processes at once.
cd /tmp
# the result line starts with the algorithm's name, with a space for a dash: "sha256", "aes-256 cbc"
one() { openssl speed -elapsed "$1" 2>/dev/null | awk -v a="$(echo "$1" | sed 's/-cbc$/ cbc/')" 'index($0, a) == 1 && $NF ~ /k$/ {v=$NF; sub(/k$/,"",v); printf "%.0f\n", v/1024}'; }
best() { for i in 1 2 3; do one "$1"; done | sort -n | tail -1; }
multi() { local t=0; for i in $(seq 1 24); do one "$1" > /tmp/b.$i & done; wait; for i in $(seq 1 24); do t=$((t + $(cat /tmp/b.$i))); done; rm -f /tmp/b.*; echo $t; }
echo "sha256 single $(best sha256) MB/s, 24 threads $(multi sha256) MB/s"
echo "aes-256-cbc single $(best aes-256-cbc) MB/s, 24 threads $(multi aes-256-cbc) MB/s"
