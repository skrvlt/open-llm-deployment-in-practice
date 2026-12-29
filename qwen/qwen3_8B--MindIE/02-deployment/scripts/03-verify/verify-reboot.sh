#!/bin/bash
# 整机重启全链路验证：reboot 后等机器回来 → 服务是否自动恢复
# 用法: ./m10-reboot-test.sh [HOST] [SSH_USER]
HOST="${1:-<HOST_IP>}"; SSH_USER="${2:-root}"
SSH="ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=8 $SSH_USER@$HOST"
echo "== 重启前快照 =="
$SSH 'uptime -s; docker ps --format "{{.Names}} | {{.Status}}"'
echo "== 发出 reboot =="
$SSH "reboot" 2>/dev/null
sleep 90
echo "== 轮询恢复 =="
for i in $(seq 1 40); do $SSH "echo alive" 2>/dev/null | grep -q alive && { echo "SSH恢复(第${i}轮×15s)"; break; }; sleep 15; done
for i in $(seq 1 40); do
  L=$($SSH "timeout 4 curl -s http://127.0.0.1:8000/v1/models >/dev/null 2>&1 && echo 1 || echo 0" 2>/dev/null)
  echo "第${i}轮(×15s): LLM=$L"
  [ "$L" = "1" ] && { echo "✅ 服务自动恢复"; break; }
  sleep 15
done
$SSH 'docker ps --format "{{.Names}} | {{.Status}}"; curl -s --max-time 5 http://127.0.0.1:8000/v1/models | head -c 120'
