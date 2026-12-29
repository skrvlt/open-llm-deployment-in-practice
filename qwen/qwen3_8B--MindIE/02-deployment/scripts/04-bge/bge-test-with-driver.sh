#!/bin/bash
# m7b-bge-test2.sh — 修复#11: MindIE镜像torch_npu需驱动库libascend_hal.so → 挂driver+LD_LIBRARY_PATH
MIMG='swr.cn-south-1.myhuaweicloud.com/ascendhub/mindie:2.3.0-300I-Duo-py311-openeuler24.03-lts'

echo "════ 0. 容器内定位libascend_hal.so ════"
docker rm -f bge-test 2>/dev/null
docker run --rm -v /usr/local/Ascend/driver:/usr/local/Ascend/driver:ro \
  --entrypoint bash "$MIMG" -c "find /usr/local/Ascend -name 'libascend_hal.so' 2>/dev/null; ls /usr/local/Ascend/ 2>/dev/null | head"

echo
echo "════ 1. 重起测试容器(挂driver库) ════"
docker run -d --name bge-test --network=host \
  --entrypoint bash \
  -v /usr/local/Ascend/driver:/usr/local/Ascend/driver:ro \
  -v /opt/llm/models:/opt/llm/models:ro \
  -v /opt/llm/server-install/bge-serve.py:/bge-serve.py:ro \
  "$MIMG" -c "export LD_LIBRARY_PATH=/usr/local/Ascend/driver/lib64:\$LD_LIBRARY_PATH; \
    python3 /bge-serve.py --model /opt/llm/models/bge-large-zh-v1.5 --host 127.0.0.1 --port 18001 --threads 16"
sleep 3; docker ps --filter name=bge-test --format "容器: {{.Status}}"

echo
echo "════ 2. 轮询就绪 ════"
for i in $(seq 1 24); do
  if curl -s --max-time 3 http://127.0.0.1:18001/health >/dev/null 2>&1; then
    echo "✅ 第${i}轮(×5s)就绪"; break
  fi
  docker ps --filter name=bge-test --format '{{.Status}}' | grep -q "^Up" || {
    echo "❌ 容器退出,日志尾部:"; docker logs --tail 8 bge-test; exit 1; }
  sleep 5
done

echo
echo "════ 3. 健康检查 ════"
curl -s --max-time 5 http://127.0.0.1:18001/health; echo

echo
echo "════ 4. 向量质量测试 ════"
T0=$(date +%s%N)
curl -s --max-time 60 http://127.0.0.1:18001/embed -H "Content-Type: application/json" \
  -d '{"texts":["涡轮叶片材料","turbine blade material"]}' > /tmp/bge-out.json
T1=$(date +%s%N)
python3 -c "
import json
d=json.load(open('/tmp/bge-out.json'))
print('维度:', d.get('dim'), '| 数量:', d.get('count'))
if 'embeddings' in d:
    a,b=d['embeddings']
    print('向量前5位:', [round(x,4) for x in a[:5]])
    print('中英同义句余弦相似度:', round(sum(x*y for x,y in zip(a,b)),4), '(>0.8正常)')
else:
    print('返回异常:', d)"
echo "耗时: $(( (T1-T0)/1000000 )) ms"

echo
echo "════ 5. 清理 ════"
docker rm -f bge-test >/dev/null && echo "已清理"
