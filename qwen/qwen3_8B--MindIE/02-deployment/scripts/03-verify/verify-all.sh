#!/bin/bash
# verify-all.sh — Qwen3-8B(MindIE) 一键验收
# 用法: ./verify-all.sh [BASE_URL]   (默认 http://127.0.0.1:8000)
BASE="${1:-http://127.0.0.1:8000}"
PASS=0; FAIL=0
ok(){ echo "  ✅ $1"; PASS=$((PASS+1)); }
bad(){ echo "  ❌ $1"; FAIL=$((FAIL+1)); }

echo "== 1. 容器状态 =="
C=$(docker ps --filter name=mindie-llm --format '{{.Names}} {{.Status}}' 2>/dev/null)
[ -n "$C" ] && ok "容器运行: $C" || bad "容器未运行"

echo "== 2. 启动成功标志 =="
docker exec mindie-llm grep -q "Daemon start success" /root/mindie.log 2>/dev/null && ok "Daemon start success" || bad "未找到启动成功日志"

echo "== 3. /v1/models =="
ID=$(curl -s --max-time 5 "$BASE/v1/models" | python3 -c "import json,sys;print(json.load(sys.stdin)['data'][0]['id'])" 2>/dev/null)
[ -n "$ID" ] && ok "模型: $ID" || bad "/v1/models 无响应"

echo "== 4. 对话 + /no_think 剥壳 =="
ANS=$(curl -s --max-time 60 "$BASE/v1/chat/completions" -H "Content-Type: application/json" \
  -d '{"model":"Qwen3-8B","messages":[{"role":"user","content":"用一句话介绍鲲鹏920 /no_think"}],"max_tokens":60}' \
  | python3 -c "import json,sys,re; d=json.load(sys.stdin); print(re.sub(r'<think>.*?</think>','',d['choices'][0]['message']['content'],flags=re.S).strip())" 2>/dev/null)
[ -n "$ANS" ] && ok "回答: ${ANS:0:50}" || bad "对话失败"

echo "== 5. 多轮（3 条 messages）=="
R=$(curl -s --max-time 60 "$BASE/v1/chat/completions" -H "Content-Type: application/json" \
  -d '{"model":"Qwen3-8B","messages":[{"role":"user","content":"我叫张工 /no_think"},{"role":"assistant","content":"你好张工"},{"role":"user","content":"我叫什么 /no_think"}],"max_tokens":40}' 2>/dev/null | head -c 30)
[ -n "$R" ] && ok "多轮响应正常" || bad "多轮失败"

echo "== 6. 并发 4 路 =="
T0=$(date +%s)
for i in 1 2 3 4; do
  curl -s -o /dev/null --max-time 90 "$BASE/v1/chat/completions" -H "Content-Type: application/json" \
    -d '{"model":"Qwen3-8B","messages":[{"role":"user","content":"回复OK /no_think"}],"max_tokens":20}' &
done; wait
echo "  ✅ 4 路并发完成 ($(($(date +%s)-T0))s)"

echo "== 7. 超界输入（应 HTTP 424，不截断）=="
python3 - <<'PY' > /tmp/_verify_long.json
import json
t="这是一段用于边界测试的中文文本。"*700
print(json.dumps({"model":"Qwen3-8B","messages":[{"role":"user","content":t+" /no_think"}],"max_tokens":8},ensure_ascii=False))
PY
CODE=$(curl -s -o /tmp/_verify_long_resp.json -w '%{http_code}' --max-time 60 "$BASE/v1/chat/completions" -H 'Content-Type: application/json' -d @/tmp/_verify_long.json)
[ "$CODE" = "424" ] && ok "超界返回 424" || bad "超界返回 $CODE (期望424)"
rm -f /tmp/_verify_long.json /tmp/_verify_long_resp.json

echo "== 8. 显存 =="
npu-smi info 2>/dev/null | grep -E "[0-9]+/ *21525" | head -3

echo "────────────────────────────"
echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" = "0" ]
