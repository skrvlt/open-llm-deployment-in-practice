#!/bin/bash
# m3-start.sh — 部署③+④: 权限整改 → 注入config → 启动mindieservice_daemon
# 前置: 权重已rsync到 /opt/llm/models/Qwen3-8B-w8a8s-310
set -e
MDIR=/opt/llm/models/Qwen3-8B-w8a8s-310

echo "════ 1. 权重完整性快检 ════"
ls -lh $MDIR/quant_model_weight_w8a8s.safetensors
python3 -c "import json; d=json.load(open('$MDIR/config.json')); print('quantize:', d.get('quantize'), ' torch_dtype:', d.get('torch_dtype'), ' model_type:', d.get('model_type'))"

echo
echo "════ 2. 模型目录权限整改(MindIE安全校验: 必须750) ════"
chmod -R 750 $MDIR
ls -ld $MDIR | awk '{print $1, $3, $4}'

echo
echo "════ 3. 备份并注入服务config.json ════"
docker exec mindie-llm cp /usr/local/Ascend/mindie/latest/mindie-service/conf/config.json /usr/local/Ascend/mindie/latest/mindie-service/conf/config.json.bak 2>/dev/null || true
docker cp /root/mindie-config-8000.json mindie-llm:/usr/local/Ascend/mindie/latest/mindie-service/conf/config.json
docker exec mindie-llm chmod 640 /usr/local/Ascend/mindie/latest/mindie-service/conf/config.json
echo "config.json 已注入并备份为 config.json.bak"

echo
echo "════ 4. 容器内启动 mindieservice_daemon ════"
docker exec -d mindie-llm bash -c '
source /usr/local/Ascend/ascend-toolkit/set_env.sh 2>/dev/null
source /usr/local/Ascend/nnal/atb/set_env.sh 2>/dev/null
source /usr/local/Ascend/atb-models/set_env.sh 2>/dev/null
source /usr/local/Ascend/mindie/latest/mindie-llm/set_env.sh 2>/dev/null
source /usr/local/Ascend/mindie/latest/mindie-service/set_env.sh 2>/dev/null
export MINDIE_LOG_TO_STDOUT=1
export MINDIE_LOG_LEVEL=INFO
cd /usr/local/Ascend/mindie/latest/mindie-service
nohup ./bin/mindieservice_daemon > /root/mindie.log 2>&1 &
echo "daemon PID in container: $!" >> /root/mindie.log
'
echo "已发出启动命令, 首次启动需 3~10 分钟(算子编译加载)"
