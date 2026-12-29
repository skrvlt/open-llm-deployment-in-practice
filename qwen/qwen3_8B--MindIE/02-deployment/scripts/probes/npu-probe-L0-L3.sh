#!/bin/bash
# 分层探针：定位「设备打开僵死」死点（在容器/宿主机 CANN 环境均可运行）
# 使用: docker run --rm -it --device=/dev/davinci0 --device=/dev/davinci_manager \
#         --device=/dev/devmm_svm --device=/dev/hisi_hdc \
#         -v /usr/local/Ascend/driver:/usr/local/Ascend/driver:ro \
#         <ascend-image> bash npu-probe-L0-L3.sh
set +e
echo "== L0 枚举 =="
npu-smi info | head -20 || echo "L0 npu-smi 不可用"
echo "== L1 管理通道 =="
python3 - <<'PY' 2>&1 | tail -3
import acl
acl.init()
print("soc:", acl.get_soc_name())
PY
echo "== L2 设备打开（常见死点，务必 timeout） =="
timeout 30 python3 - <<'PY' 2>&1 | tail -3
import acl, time
acl.init()
t=time.time(); acl.rt.set_device(0); print(f"set_device OK, {time.time()-t:.2f}s")
PY
[ $? -eq 124 ] && echo "L2 僵死(timeout) → 查驱动/固件（dmesg | grep -i VPD / AER）"
echo "== L3 首个计算 =="
timeout 60 python3 - <<'PY' 2>&1 | tail -3
import torch, torch_npu
x=torch.randn(2,2).npu()
print("torch.npu OK:", torch.npu.get_device_name(0), x.sum().item())
PY
echo "== dmesg 关键证据（VPD/AER） =="
dmesg 2>/dev/null | grep -iE "vpd access|completer abort|aer_status" | tail -5
