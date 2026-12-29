# 排障纪实：Atlas 310P「设备打开僵死」——出厂驱动/固件 VPD bug

> 结局：✅ 已根治（驱动 25.5.2→**25.5.1** + 固件 1.82.22.8.220→**7.8.0.6.201** 成套换血）。
> 曾阻断所有 NPU 推理部署（vLLM、MindIE、torch_npu 全部死在同一步）。

## 1. 现象

```
import acl
acl.init()                    # ✓
acl.rt.get_device_count()     # ✓ 返回 1
acl.rt.set_device(0)          # ✗ 永久僵死（不报错不崩溃，0 CPU），只能超时强杀
torch.randn(3,4).npu()        # ✗ 同样僵死（内部也走 set_device）
```
`npu-smi info` 全程正常（双卡 OK、温度正常、显存基线正常）。**查得到卡，用不了卡。**

## 2. 分层排除

| 实验 | 结果 | 结论 |
|---|---|---|
| CANN 8.5（MindIE 镜像内）set_device | 僵死 | — |
| CANN 9.1（vLLM 镜像内）torch.npu | 僵死 | — |
| CANN 9.0.1（宿主机）set_device | 僵死 | **三栈同死 → CANN 无辜** |
| 容器 privileged 全开 | 僵死 47s | — |
| 容器不挂驱动 | 立刻报 `libascend_hal.so not found` | 驱动库来自宿主机 |
| 普通容器四件套 | 僵死 47s | **容器/裸机变量排除** |

**分层探针法（后续每次驱动变更都复测；见 `02-deployment/scripts/probes/npu-probe-L0-L3.sh`）**：
L0 `npu-smi`（枚举）→ L1 `acl.get_soc_name()`（管理通道）→ **L2 `acl.rt.set_device()`（死点）** → L3 `torch.randn().npu()`。
本例 L0/L1 过，L2/L3 死 → 死点钉在「设备打开」。

## 3. 现场取证（不杀僵死进程）

- `/proc/<pid>/syscall`：线程卡在 `logic_wait_cq_report`（等完成队列上报）
- `wchan`/`stack`：HDC 等回复 `hdcdrv_recv_peek_wait`；主线程 nanosleep 轮询（S 状态，不占CPU）
- 打开的 fd：只有 `/dev/davinci_manager` + `/dev/hisi_hdc`（davinci0 还没打开）
- 无 D 状态线程 → 不是内核死锁，是用户态无限等待
- dmesg 同一时段：
```
AER: aer_status: 0x00008000          # Completer Abort（设备主动拒绝）
AER: aer_agent=Completer ID
devdrv_device_driver 0000:01:00.0: VPD access failed.
This is likely a firmware bug on this device.
Contact the card vendor for a firmware update
```

**机制链**：`set_device` → 驱动初始化访问 VPD 区 → 卡固件返回错误 → PCIe Completer Abort → AER 恢复通道但本轮交互已断 → runtime 无超时/重试 → 永久等待。

## 4. 被排除的假设（避免误改系统）

| 假设 | 验证 | 结论 |
|---|---|---|
| `smmu.bypassdev` GRUB 参数导致 | 官方文档中原样出现=出厂标配；对应 PCI 设备不存在 | ❌ 排除（避免误改 GRUB）|
| 屏蔽 AER 或许能好 | `setpci` 写 UE Mask 寄存器读回 0（平台保护）；且 Completer Abort 是卡主动拒绝 | ❌ 治标不治本 |
| PCIe 物理链路 | 两卡 LnkSta 一致（Gen4 16GT/s x8，x8 是设计常态） | ❌ 排除 |

## 5. 文献锁弹药

- 社区同款病例（Atlas 300I Duo）：device_count 过、首个 NPU 操作活锁、AER Completer Abort、同款 VPD 报错；**根因=宿主机驱动版本**，换驱动后探针 0.7 秒通过。
- 官方 AER/驱动文档：Completer Abort 语义；驱动/固件须先卸载再装。
- 社区实证可跑组合：**驱动 25.5.1 + 固件 7.8.0.6.201**。

## 6. 解决：成套换血（~10 分钟）

```bash
# 1) 卸出厂驱动（保留原包以备硬件维修，但装回会复现故障）
./<driver 25.5.2>.run --uninstall
# 2) 装 25.5.1
./Ascend-hdk-310p-npu-driver_25.5.1_linux-aarch64.run --full --install-for-all
# 3) 刷固件 7.8.0.6.201（两卡）
./Ascend-hdk-310p-npu-firmware_7.8.0.6.201.run --full
# 4) 复测探针
```
结果：L2 PASS（6.12s）、L3 PASS、VPD 报错 0、AER 无新增，双卡正常（MindIE 随后一次点火成功）。

## 7. 方法论沉淀

1. **分层探针**：枚举 / 管理 / 设备打开 / 首个计算——把死点钉到具体一层。
2. **僵死不等于黑盒**：不杀进程，解剖 `/proc`；`dmesg` 是金矿。
3. **横竖排除**：横向换 CANN、纵向换容器形态，两侧都死 → 问题在共同依赖（驱动/硬件）。
4. **改系统前检索**：先查官方文档+社区同款疾病，不被假设带偏。
5. **证据链闭环再动手**：症状→等待点→总线错误→设备行为→社区同款→实证组合。
