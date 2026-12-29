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
# 开启官方 Prometheus 指标接口(:1027/metrics), 默认关闭; 2026-12-15 用户裁定开启
export MIES_SERVICE_MONITOR_MODE=1
cd /usr/local/Ascend/mindie/latest/mindie-service
nohup ./bin/mindieservice_daemon > /root/mindie.log 2>&1 &
DPID=$!
echo "entrypoint: daemon started as pid $DPID (container pid1=$$)"
# daemon退出则容器退出, 交由restart=always拉起
wait $DPID
