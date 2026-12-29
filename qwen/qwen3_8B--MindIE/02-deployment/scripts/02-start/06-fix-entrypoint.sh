#!/bin/bash
# m6-fix-entry.sh — 修复开机自启容器: daemon不能当PID1(errno1), nohaw+wait; config挂载改rw; 轮询查容器内日志
set -e
MIMG='swr.cn-south-1.myhuaweicloud.com/ascendhub/mindie:2.3.0-300I-Duo-py311-openeuler24.03-lts'

echo "════ 1. 重写入口脚本(daemon后台+主进程wait, 绝不exec) ════"
cat > /opt/llm/mindie-entry.sh <<'EOF'
#!/bin/bash
# MindIE daemon 自启入口(容器entrypoint)
# 坑#7: daemon不能exec顶替PID1 —— setpgid()对进程组长返回EPERM(errno1)
# 正确姿势: nohup后台起daemon, 主脚本wait当PID1
source /usr/local/Ascend/ascend-toolkit/set_env.sh 2>/dev/null
source /usr/local/Ascend/nnal/atb/set_env.sh 2>/dev/null
source /usr/local/Ascend/atb-models/set_env.sh 2>/dev/null
source /usr/local/Ascend/mindie/latest/mindie-llm/set_env.sh 2>/dev/null
source /usr/local/Ascend/mindie/latest/mindie-service/set_env.sh 2>/dev/null
export MINDIE_LOG_TO_STDOUT=1
export MINDIE_LOG_LEVEL=INFO
cd /usr/local/Ascend/mindie/latest/mindie-service
nohup ./bin/mindieservice_daemon > /root/mindie.log 2>&1 &
DPID=$!
echo "entrypoint: daemon started as pid $DPID (container pid1=$$)"
# daemon退出则容器退出, 交由restart=always拉起
wait $DPID
EOF
chmod 750 /opt/llm/mindie-entry.sh

echo "════ 2. 权限整改(外挂文件按MindIE安全套件) ════"
# 坑#4: 外挂config.json必须640(宿主机权限=容器内权限)
chmod 640 /root/mindie-config-8000.json
ls -l /root/mindie-config-8000.json | awk '{print "config:", $1}'
ls -l /opt/llm/mindie-entry.sh | awk '{print "entry: ", $1}'

echo
echo "════ 3. 重建容器(config挂载改rw: daemon启动时会回写动态日志配置) ════"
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
  -v /root/mindie-config-8000.json:/usr/local/Ascend/mindie/latest/mindie-service/conf/config.json \
  -v /opt/llm/mindie-entry.sh:/entrypoint.sh:ro \
  --entrypoint /entrypoint.sh \
  "$MIMG"

echo
echo "════ 4. 轮询容器内日志(坑#8: nohup重定向后docker logs里没有daemon输出) ════"
for i in $(seq 1 50); do
  LOG=$(docker exec mindie-llm tail -3 /root/mindie.log 2>/dev/null)
  if echo "$LOG" | grep -q "Daemon start success"; then echo "✅ 成功(第${i}轮×10s)"; break; fi
  if echo "$LOG" | grep -qE "ERROR|Aborted|core dump"; then echo "❌ 第${i}轮见错误:"; docker exec mindie-llm tail -15 /root/mindie.log; exit 1; fi
  sleep 10
done
docker exec mindie-llm tail -2 /root/mindie.log 2>/dev/null

echo
echo "════ 5. 复验 ════"
docker inspect mindie-llm --format 'RestartPolicy: {{.HostConfig.RestartPolicy.Name}}'
systemctl is-enabled docker | sed 's/^/docker服务开机自启: /'
curl -s --max-time 10 http://127.0.0.1:8000/v1/models | python3 -c "import json,sys; print('模型:', json.load(sys.stdin)['data'][0]['id'])" 2>/dev/null || echo "⚠️ 端口未就绪,需人工看日志"
