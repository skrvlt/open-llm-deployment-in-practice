#!/bin/bash
# m8-bge-migrate.sh — BGE 正式迁移至 MindIE 镜像(方案b落地)
# 依据手册: 坑#11(挂driver库+LD_LIBRARY_PATH) 坑#12(语义验收用中文对照)
MIMG='swr.cn-south-1.myhuaweicloud.com/ascendhub/mindie:2.3.0-300I-Duo-py311-openeuler24.03-lts'

echo "════ 1. 清理旧容器(vllm镜像时代的尸体) ════"
docker rm -f bge-embed vllm-llm 2>/dev/null
docker ps -a --format "{{.Names}}" | grep -E "bge|vllm" || echo "旧容器已清空"

echo
echo "════ 2. 新建 mindie-bge(MindIE镜像, 纯CPU, 8001, 自启) ════"
docker run -d --name mindie-bge --restart=always \
  --network=host \
  --entrypoint bash \
  -v /usr/local/Ascend/driver:/usr/local/Ascend/driver:ro \
  -v /opt/llm/models:/opt/llm/models:ro \
  -v /opt/llm/server-install/bge-serve.py:/bge-serve.py:ro \
  "$MIMG" -c "export LD_LIBRARY_PATH=/usr/local/Ascend/driver/lib64:\$LD_LIBRARY_PATH; \
    exec python3 /bge-serve.py --model /opt/llm/models/bge-large-zh-v1.5 \
    --host 0.0.0.0 --port 8001 --threads 48"
sleep 3
docker ps --filter name=mindie-bge --format "容器: {{.Status}} | {{.Names}}"

echo
echo "════ 3. 轮询就绪(48线程CPU加载) ════"
for i in $(seq 1 24); do
  if curl -s --max-time 3 http://127.0.0.1:8001/health >/dev/null 2>&1; then
    echo "✅ 第${i}轮(×5s)就绪"; break
  fi
  docker ps --filter name=mindie-bge --format '{{.Status}}' | grep -q "^Up" || {
    echo "❌ 容器退出:"; docker logs --tail 8 mindie-bge; exit 1; }
  sleep 5
done

echo
echo "════ 4. 验收 ════"
echo "── health ──"
curl -s --max-time 5 http://127.0.0.1:8001/health; echo
echo "── 中文语义对照(坑#12正确测法) ──"
curl -s --max-time 60 http://127.0.0.1:8001/embed -H "Content-Type: application/json" \
  -d '{"texts":["涡轮叶片的材料","涡轮叶片用什么材料","今天午餐吃什么好"]}' > /tmp/b.json
python3 -c "
import json
d=json.load(open('/tmp/b.json'))
a,b,c=d['embeddings']
cos=lambda x,y: sum(p*q for p,q in zip(x,y))
print('同义句:', round(cos(a,b),4), '(>0.85✓)  无关句:', round(cos(a,c),4), '(<0.4✓)')"
echo "── 稳态延迟(warmup 3轮后测5轮) ──"
for w in 1 2 3; do curl -s --max-time 30 http://127.0.0.1:8001/embed -H "Content-Type: application/json" -d '{"texts":["预热"]}' >/dev/null; done
TOT=0
for i in 1 2 3 4 5; do
  T0=$(date +%s%N)
  curl -s --max-time 30 http://127.0.0.1:8001/embed -H "Content-Type: application/json" -d '{"texts":["单侧涡扇发动机的结构特点"]}' >/dev/null
  T1=$(date +%s%N); MS=$(( (T1-T0)/1000000 )); TOT=$((TOT+MS)); printf "%dms " $MS
done
echo ""; echo "平均: $((TOT/5)) ms/句"

echo
echo "════ 5. 双服务终态 ════"
docker ps --format "{{.Names}} | {{.Status}}" | grep mindie
timeout 6 curl -s http://127.0.0.1:8000/v1/models | python3 -c "import json,sys; print('8000 LLM:', json.load(sys.stdin)['data'][0]['id'])" 2>/dev/null
timeout 6 curl -s http://127.0.0.1:8001/health | python3 -c "import json,sys; d=json.load(sys.stdin); print('8001 BGE:', d['status'], 'dim='+str(d['dim']))" 2>/dev/null
