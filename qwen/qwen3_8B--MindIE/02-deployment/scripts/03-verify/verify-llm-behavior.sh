#!/bin/bash
# m9-llm-verify.sh — LLM侧收尾验证: /no_think / 多轮 / 并发 / 长输入边界
EP=http://127.0.0.1:8000/v1/chat/completions
ask() { curl -s --max-time 120 $EP -H "Content-Type: application/json" -d "$1"; }

echo "════ A. /no_think 软开关实测 ════"
echo "── A1 不带软开关(默认thinking) ──"
ask '{"model":"Qwen3-8B","messages":[{"role":"user","content":"(通用服务器)是什么服务器"}],"max_tokens":80}' \
 | python3 -c "import json,sys; c=json.load(sys.stdin)['choices'][0]['message']['content']; print('含<think>:', '<think>' in c, '| 字数:', len(c)); print(c[:120])"
echo "── A2 带软开关 ──"
ask '{"model":"Qwen3-8B","messages":[{"role":"user","content":"(通用服务器)是什么服务器 /no_think"}],"max_tokens":80}' \
 | python3 -c "import json,sys; c=json.load(sys.stdin)['choices'][0]['message']['content']; print('含<think>:', '<think>' in c, '| 字数:', len(c)); print(c[:120])"

echo
echo "════ B. 多轮对话(3条messages) ════"
ask '{"model":"Qwen3-8B","messages":[{"role":"user","content":"我叫张工 /no_think"},{"role":"assistant","content":"你好张工"},{"role":"user","content":"我叫什么名字 /no_think"}],"max_tokens":40}' \
 | python3 -c "import json,sys; print(json.load(sys.stdin)['choices'][0]['message']['content'][:80])"

echo
echo "════ C. 并发吞吐(4路同发) ════"
for i in 1 2 3 4; do
  ( T0=$(date +%s%N)
    ask "{\"model\":\"Qwen3-8B\",\"messages\":[{\"role\":\"user\",\"content\":\"用一句话介绍鲲鹏920处理器 /no_think\"}],\"max_tokens\":60}" >/tmp/c$i.json
    T1=$(date +%s%N); echo "路$i: $(( (T1-T0)/1000000 ))ms" ) &
done; wait
for i in 1 2 3 4; do python3 -c "import json; d=json.load(open('/tmp/c$i.json')); print('路$i 答案:', d['choices'][0]['message']['content'][:40])" 2>/dev/null; done

echo
echo "════ D. 长输入边界(maxInputTokenLen=7168) ════"
python3 - <<'PYEOF' > /tmp/long-req.json
import json
# 构造约8000 token中文长输入(逐字约8000+)
text = "鲲鹏920处理器是华为自主研发的ARM架构服务器芯片，采用7纳米工艺制造，支持48个物理核心。" * 180
req = {"model":"Qwen3-8B","messages":[{"role":"user","content":text+"\n\n上面文本讲的是什么 /no_think"}],"max_tokens":30}
print(json.dumps(req, ensure_ascii=False))
PYEOF
wc -c /tmp/long-req.json | awk '{print "请求体大小:", $1, "字节"}'
T0=$(date +%s%N)
curl -s --max-time 180 $EP -H "Content-Type: application/json" -d @/tmp/long-req.json > /tmp/long-resp.json
RC=$?
T1=$(date +%s%N)
echo "curl退出码: $RC | 耗时: $(( (T1-T0)/1000000 ))ms"
python3 -c "
import json
try:
    d=json.load(open('/tmp/long-resp.json'))
    if 'choices' in d:
        print('✅ 正常应答:', d['choices'][0]['message']['content'][:60])
        u=d.get('usage',{}); print('usage:', u)
    else:
        print('❌ 错误响应:', json.dumps(d, ensure_ascii=False)[:200])
except Exception as e:
    print('❌ 解析失败:', e, open('/tmp/long-resp.json').read()[:200])"
