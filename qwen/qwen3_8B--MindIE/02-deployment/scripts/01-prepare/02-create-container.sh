#!/bin/bash
# m2-container.sh — 起MindIE容器 + 读取默认config.json结构
MIMG='swr.cn-south-1.myhuaweicloud.com/ascendhub/mindie:2.3.0-300I-Duo-py311-openeuler24.03-lts'

echo "════ 1. 清理同名容器(如有) ════"
docker rm -f mindie-llm 2>/dev/null; echo "done"

echo "════ 2. 启动 mindie-llm 容器 ════"
docker run -itd --name mindie-llm \
  --net=host --ipc=host --shm-size=16g \
  --device=/dev/davinci0 \
  --device=/dev/davinci_manager \
  --device=/dev/devmm_svm \
  --device=/dev/hisi_hdc \
  -v /usr/local/Ascend/driver:/usr/local/Ascend/driver:ro \
  -v /usr/local/Ascend/firmware:/usr/local/Ascend/firmware:ro \
  -v /usr/local/dcmi:/usr/local/dcmi:ro \
  -v /usr/local/bin/npu-smi:/usr/local/bin/npu-smi:ro \
  -v /etc/ascend_install.info:/etc/ascend_install.info:ro \
  -v /opt/llm/models:/opt/llm/models:ro \
  "$MIMG" bash
docker ps --filter name=mindie-llm --format "{{.Status}}  {{.Image}}"

echo
echo "════ 3. 镜像内 mindie-service 默认config.json 全文 ════"
docker exec mindie-llm cat /usr/local/Ascend/mindie/latest/mindie-service/conf/config.json

echo
echo "════ 4. 容器内可见设备与软件版本 ════"
docker exec mindie-llm bash -c 'ls /dev/davinci* 2>/dev/null; cat /usr/local/Ascend/mindie/latest/mindie-service/version.info 2>/dev/null | head -3'
