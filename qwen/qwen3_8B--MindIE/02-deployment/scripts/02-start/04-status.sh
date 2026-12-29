#!/bin/bash
# m4-status.sh — 部署④监视: 轮询启动日志直到出现成功/失败标志
for i in $(seq 1 60); do
  OUT=$(docker exec mindie-llm tail -5 /root/mindie.log 2>/dev/null)
  if echo "$OUT" | grep -q "Daemon start success"; then
    echo "════ ✅ 启动成功 ════"; docker exec mindie-llm tail -20 /root/mindie.log; exit 0
  fi
  if echo "$OUT" | grep -qE "ERROR|Error|failed|core dump|Aborted"; then
    echo "════ ❌ 检测到报错 ════"; docker exec mindie-llm tail -40 /root/mindie.log; exit 1
  fi
  sleep 10
done
echo "════ ⏳ 10分钟仍未出结果, 当前日志尾部: ════"
docker exec mindie-llm tail -30 /root/mindie.log
