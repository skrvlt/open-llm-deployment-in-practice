#!/bin/bash
# m7-bge-test.sh — 验证 BGE 能否借 MindIE 镜像环境跑(纯CPU,一次性容器,测试端口18001)
MIMG='swr.cn-south-1.myhuaweicloud.com/ascendhub/mindie:2.3.0-300I-Duo-py311-openeuler24.03-lts'

echo "════ 1. 起一次性测试容器(MindIE镜像,无NPU设备) ════"
docker rm -f bge-test 2>/dev/null
docker run -d --name bge-test --network=host \
  --entrypoint python3 \
  -v /opt/llm/models:/opt/llm/models:ro \
  -v /opt/llm/server-install/bge-serve.py:/bge-serve.py:ro \
  "$MIMG" /bge-serve.py --model /opt/llm/models/bge-large-zh-v1.5 \
    --host 127.0.0.1 --port 18001 --threads 16
sleep 2; docker ps --filter name=bge-test --format "容器: {{.Status}}"

echo
echo "════ 2. 轮询就绪(CPU加载模型约1分钟) ════"
for i in $(seq 1 24); do
  if curl -s --max-time 3 http://127.0.0.1:18001/health >/dev/null 2>&1; then
    echo "✅ 第${i}轮(×5s)就绪"; break
  fi
  docker ps --filter name=bge-test --format '{{.Status}}' | grep -q "^Up" || {
    echo "❌ 容器退出,日志:"; docker logs --tail 10 bge-test; exit 1; }
  sleep 5
done

echo
echo "════ 3. 健康检查 ════"
curl -s --max-time 5 http://127.0.0.1:18001/health; echo

echo
echo "════ 4. 向量质量测试(中英同义句,相似度应>0.8) ════"
T0=$(date +%s%N)
curl -s --max-time 30 http://127.0.0.1:18001/embed -H "Content-Type: application/json" \
  -d '{"texts":["涡轮叶片材料","turbine blade material"]}' > /tmp/bge-out.json
T1=$(date +%s%N)
python3 -c "
import json
d=json.load(open('/tmp/bge-out.json'))
print('维度:', d['dim'], '| 数量:', d['count'])
v=d['embeddings'][0]
print('向量前5位:', [round(x,4) for x in v[:5]])
a,b=d['embeddings']
dot=sum(x*y for x,y in zip(a,b))  # 已L2归一化,点积=余弦
print('中英同义句余弦相似度:', round(dot,4), '(>0.8为语义对齐正常)')
"
echo "耗时: $(( (T1-T0)/1000000 )) ms"

echo
echo "════ 5. 清理测试容器 ════"
docker rm -f bge-test >/dev/null && echo "已清理, 生产容器未受任何影响"
