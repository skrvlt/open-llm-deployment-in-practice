#!/bin/bash
# m11-bge-switch.sh — 8001 切换到 vllm镜像(在线查询0.9s) 坑#13纪律: 先立新验通→删旧→绑8001
VIMG='vllm-ascend:v0.23.0.post1-310p'
MODEL=/opt/llm/models/bge-large-zh-v1.5

echo "════ 1. 立新容器 @18003 (vllm镜像, 16线程=实测最优且省核) ════"
docker rm -f bge-new >/dev/null 2>&1
docker run -d --name bge-new --network=host --entrypoint bash \
  -v /usr/local/Ascend/driver:/usr/local/Ascend/driver:ro \
  -v /opt/llm/models:/opt/llm/models:ro \
  -v /opt/llm/server-install/bge-serve.py:/bge-serve.py:ro \
  "$VIMG" -c "export LD_LIBRARY_PATH=/usr/local/Ascend/driver/lib64:\$LD_LIBRARY_PATH; \
    exec python3 /bge-serve.py --model $MODEL --host 127.0.0.1 --port 18003 --threads 16"
for i in $(seq 1 24); do
  curl -s --max-time 3 http://127.0.0.1:18003/health >/dev/null 2>&1 && { echo "✅ 就绪(第${i}轮×5s)"; break; }
  docker ps --filter name=bge-new --format '{{.Status}}' | grep -q "^Up" || { echo "❌ 起不来:"; docker logs --tail 6 bge-new; exit 1; }
  sleep 5
done

echo
echo "════ 2. 语义验收(坑#12正确测法) ════"
curl -s --max-time 60 http://127.0.0.1:18003/embed -H "Content-Type: application/json" \
  -d '{"texts":["涡轮叶片的材料","涡轮叶片用什么材料","今天午餐吃什么好"]}' > /tmp/b.json
python3 -c "
import json
d=json.load(open('/tmp/b.json')); a,b,c=d['embeddings']
cos=lambda x,y: sum(p*q for p,q in zip(x,y))
ok1, ok0 = cos(a,b)>0.85, cos(a,c)<0.4
print('同义:', round(cos(a,b),3), '(>0.85)', '无关:', round(cos(a,c),3), '(<0.4)', '→', '✅通过' if ok1 and ok0 else '❌不通过')
exit(0 if ok1 and ok0 else 1)" || { echo "验收失败, 旧容器未动, 零风险回退"; exit 1; }

echo
echo "════ 3. 验通→删旧→建正式 bge-embed @8001 ════"
docker rm -f bge-new mindie-bge >/dev/null 2>&1
docker run -d --name bge-embed --restart=always \
  --network=host --entrypoint bash \
  -v /usr/local/Ascend/driver:/usr/local/Ascend/driver:ro \
  -v /opt/llm/models:/opt/llm/models:ro \
  -v /opt/llm/server-install/bge-serve.py:/bge-serve.py:ro \
  "$VIMG" -c "export LD_LIBRARY_PATH=/usr/local/Ascend/driver/lib64:\$LD_LIBRARY_PATH; \
    exec python3 /bge-serve.py --model $MODEL --host 0.0.0.0 --port 8001 --threads 16"
for i in $(seq 1 24); do
  curl -s --max-time 3 http://127.0.0.1:8001/health >/dev/null 2>&1 && { echo "✅ 8001就绪(第${i}轮×5s)"; break; }
  sleep 5
done

echo
echo "════ 4. 终验: 语义+延迟+warmup后单句5轮 ════"
for w in 1 2 3; do curl -s --max-time 30 http://127.0.0.1:8001/embed -H "Content-Type: application/json" -d '{"texts":["预热"]}' >/dev/null; done
T=0
for i in 1 2 3 4 5; do
  MS=$(curl -s --max-time 30 http://127.0.0.1:8001/embed -H "Content-Type: application/json" \
    -d '{"texts":["涡轮叶片的材料选择需要考虑哪些因素"]}' -o /dev/null -w "%{time_total}")
  T=$(python3 -c "print($T+$MS)")
done
python3 -c "print('单句均值: %.0f ms (MindIE镜像时代为~6000ms)' % ($T/5*1000))"
docker ps --format "{{.Names}} | {{.Status}} | {{.Image}}" | grep -E "mindie|bge"
docker inspect bge-embed --format "重启策略: {{.HostConfig.RestartPolicy.Name}}"
