#!/bin/bash
set -e
P=/opt/llm/qwen3_8B--MindIE
IMG='swr.cn-south-1.myhuaweicloud.com/ascendhub/mindie:2.3.0-300I-Duo-py311-openeuler24.03-lts'

echo "════ 0. 备份现状 ════"
docker inspect mindie-llm > /root/mindie-llm-inspect-20261229.json
cp -p /root/mindie-config-8000.json /root/mindie-config-8000.json.bak-20261229
echo "inspect + config 已备份"

echo "════ 1. 建配对目录 + 移动源文件 ════"
mkdir -p $P
chmod 755 $P
mv /opt/llm/models/Qwen3-8B-w8a8s-310 $P/Qwen3-8B-w8a8s-310
mv /opt/llm/mindie-2.3.0-300I-Duo/mindie-2.3.0-300I-Duo-arm64.tar $P/
cp -p /opt/llm/mindie-entry.sh $P/mindie-entry.sh
cp -p /root/mindie-config-8000.json $P/mindie-config-8000.json
ls -la $P | awk 'NR>3{print $1,$5,$9}'

echo "════ 2. 指纹文件 ════"
cd $P
( cd Qwen3-8B-w8a8s-310 && sha256sum * ) > 01-权重指纹.txt
sha256sum mindie-2.3.0-300I-Duo-arm64.tar > 02-镜像校验.txt
echo " 01 行数: $(wc -l < 01-权重指纹.txt) | 02: $(cat 02-镜像校验.txt | cut -c1-70)"

echo "════ 3. 改 config 模型路径 ════"
sed -i 's#/opt/llm/models/Qwen3-8B-w8a8s-310#/opt/llm/qwen3_8B--MindIE/Qwen3-8B-w8a8s-310#g' /root/mindie-config-8000.json
grep -n modelWeightPath /root/mindie-config-8000.json
cp -p /root/mindie-config-8000.json $P/mindie-config-8000.json

echo "════ 4. 重建 mindie-llm 容器（新挂载路径） ════"
docker rm -f mindie-llm >/dev/null
docker run -d --name mindie-llm --restart=always \
  --net=host --ipc=host --shm-size=16g \
  --device=/dev/davinci0 --device=/dev/davinci_manager --device=/dev/devmm_svm --device=/dev/hisi_hdc \
  -v /usr/local/Ascend/driver:/usr/local/Ascend/driver:ro \
  -v /usr/local/Ascend/firmware:/usr/local/Ascend/firmware:ro \
  -v /usr/local/dcmi:/usr/local/dcmi:ro \
  -v /usr/local/bin/npu-smi:/usr/local/bin/npu-smi:ro \
  -v /etc/ascend_install.info:/etc/ascend_install.info:ro \
  -v $P:$P:ro \
  -v /root/mindie-config-8000.json:/usr/local/Ascend/mindie/latest/mindie-service/conf/config.json \
  -v /opt/llm/mindie-entry.sh:/entrypoint.sh:ro \
  --entrypoint /entrypoint.sh \
  "$IMG" >/dev/null
echo "容器已重建, 等待 daemon..."

echo "════ 5. 等待就绪 + 验收 ════"
for i in $(seq 1 30); do
  LOG=$(docker exec mindie-llm tail -3 /root/mindie.log 2>/dev/null || true)
  echo "$LOG" | grep -q "Daemon start success" && { echo "✅ 第${i}轮×5s 就绪"; break; }
  sleep 5
done
docker exec mindie-llm tail -2 /root/mindie.log 2>/dev/null | tail -1
curl -s --max-time 8 http://127.0.0.1:8000/v1/models | python3 -c "import json,sys; print('8000:', json.load(sys.stdin)['data'][0]['id'])" 2>/dev/null || echo "❌ 8000 未就绪"
curl -s --max-time 60 http://127.0.0.1:8000/v1/chat/completions -H "Content-Type: application/json" \
  -d '{"model":"Qwen3-8B","messages":[{"role":"user","content":"整理后报平安 /no_think"}],"max_tokens":30}' \
  | python3 -c "import json,sys,re; print('对话:', re.sub(r'<think>.*?</think>','',json.load(sys.stdin)['choices'][0]['message']['content'],flags=re.S).strip()[:40])" 2>/dev/null || echo "❌ 对话失败"
echo "── 最终挂载 ──"; docker inspect mindie-llm --format '{{range .Mounts}}{{.Source}} -> {{.Destination}}{{println}}{{end}}' | grep qwen3
