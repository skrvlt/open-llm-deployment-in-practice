#!/bin/bash
# p2-verify.sh — P2-A 重启后验证
LOG=/root/p2-verify.log
MIMG='swr.cn-south-1.myhuaweicloud.com/ascendhub/mindie:2.3.0-300I-Duo-py311-openeuler24.03-lts'
DMOUNT="--device /dev/davinci0 --device /dev/davinci_manager --device /dev/devmm_svm --device /dev/hisi_hdc -v /usr/local/Ascend/driver:/usr/local/Ascend/driver:ro -v /usr/local/dcmi:/usr/local/dcmi:ro -v /usr/local/bin/npu-smi:/usr/local/bin/npu-smi:ro -v /etc/ascend_install.info:/etc/ascend_install.info:ro"
{
echo "════ P2-A 验证 $(date '+%F %T') ════"
echo "── 1. 启动时间 ──"; uptime
echo "── 2. npu-smi 双卡 ──"
npu-smi info | grep -E "310P3|Health" | head -6
echo "── 3. 固件版本(变化?) ──"
for i in 1 4; do echo -n "卡$i: "; npu-smi info -t board -i $i 2>/dev/null | grep -i "Firmware Version"; done
echo "── 4. 驱动版本 ──"
grep -E "^Version|package_version" /usr/local/Ascend/driver/version.info
echo "── 5. VPD报错检查 ──"
echo "VPD access failed 次数 = $(dmesg | grep -c 'VPD access failed')"
echo "── 6. docker ──"
systemctl is-active docker >/dev/null 2>&1 || systemctl start docker; sleep 3
systemctl is-active docker
echo "── 7. L2探针 set_device(上次死点) ──"
T0=$(date +%s)
timeout 75 docker run --rm $DMOUNT "$MIMG" timeout 60 python3 -u -c "import acl,time as t; acl.init(); t0=t.time(); acl.rt.set_device(0); print(f'>>> L2 PASS set_device耗时 {t.time()-t0:.2f}s')"
echo "[L2] 退出码=$?"
echo "── 8. L3探针 torch.npu ──"
timeout 75 docker run --rm $DMOUNT "$MIMG" timeout 60 python3 -u -c "import torch,torch_npu; x=torch.randn(3,4).npu(); print('>>> L3 PASS sum =', x.sum().item())"
echo "[L3] 退出码=$?"
echo "── 9. AER事件总数 ──"
echo "dmesg AER计数 = $(dmesg | grep -c 'AER:')"
echo "════ 验证完毕 $(date '+%T') ════"
} 2>&1 | tee $LOG
