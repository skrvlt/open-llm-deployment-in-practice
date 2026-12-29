#!/bin/bash
# m5-autostart.sh — 重建 mindie-llm 为开机自启形态
# 链路: 系统开机 → docker服务(已enable) → restart=always拉起容器 → entrypoint自动跑daemon
set -e
MIMG='swr.cn-south-1.myhuaweicloud.com/ascendhub/mindie:2.3.0-300I-Duo-py311-openeuler24.03-lts'

echo "════ 1. 写自启入口脚本(宿主机持久) ════"
cat > /opt/llm/mindie-entry.sh <<'EOF'
#!/bin/bash
# MindIE daemon 自启入口(容器entrypoint)
source /usr/local/Ascend/ascend-toolkit/set_env.sh 2>/dev/null
source /usr/local/Ascend/nnal/atb/set_env.sh 2>/dev/null
source /usr/local/Ascend/atb-models/set_env.sh 2>/dev/null
source /usr/local/Ascend/mindie/latest/mindie-llm/set_env.sh 2>/dev/null
source /usr/local/Ascend/mindie/latest/mindie-service/set_env.sh 2>/dev/null
export MINDIE_LOG_TO_STDOUT=1
export MINDIE_LOG_LEVEL=INFO
cd /usr/local/Ascend/mindie/latest/mindie-service
exec ./bin/mindieservice_daemon
EOF
chmod 750 /opt/llm/mindie-entry.sh
ls -l /opt/llm/mindie-entry.sh

echo
echo "════ 2. 重建容器(自启+配置外挂) ════"
docker rm -f mindie-llm
docker run -itd --name mindie-llm --restart=always \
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
  -v /root/mindie-config-8000.json:/usr/local/Ascend/mindie/latest/mindie-service/conf/config.json:ro \
  -v /opt/llm/mindie-entry.sh:/entrypoint.sh:ro \
  --entrypoint /entrypoint.sh \
  "$MIMG"
docker ps --filter name=mindie-llm --format "{{.Status}} | {{.Names}}"

echo
echo "════ 3. 等待daemon就绪(容器内日志) ════"
for i in $(seq 1 40); do
  if docker logs mindie-llm 2>&1 | tail -3 | grep -q "Daemon start success"; then
    echo "✅ Daemon start success (第${i}次轮询)"; break
  fi
  sleep 10
done
docker logs mindie-llm 2>&1 | tail -2

echo
echo "════ 4. 重启策略与docker服务自启确认 ════"
docker inspect mindie-llm --format 'RestartPolicy: {{.HostConfig.RestartPolicy.Name}}'
systemctl is-enabled docker 2>/dev/null | sed 's/^/docker服务开机自启: /'

echo
echo "════ 5. 端到端复验 ════"
curl -s --max-time 10 http://127.0.0.1:8000/v1/models | python3 -c "import json,sys; print('模型:', json.load(sys.stdin)['data'][0]['id'])"
